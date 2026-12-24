#!/usr/bin/env python3
"""Keep a shared folder group-readable/writable for one group, whoever creates the files.

One process, raw inotify. Events only mark paths dirty; after a short debounce
the dirty paths go through a work queue to a small worker pool. A dirty
directory marked as "tree" is re-scanned directory by directory (also in
parallel through the queue) and absorbs every pending path below it. Nothing
here depends on NixOS, so it can be run against a scratch directory.

Fix rules: never follow symlinks, chgrp to the target group, g+rw on files
(g+x only if some exec bit is set), g+rwx on directories (setgid kept), and
touch a path only when something differs (no attrib-event loops).
"""
import argparse
import collections
import ctypes
import errno
import grp
import os
import select
import signal
import stat
import struct
import sys
import threading
import time

IN_ATTRIB = 0x00000004
IN_CLOSE_WRITE = 0x00000008
IN_MOVED_FROM = 0x00000040
IN_MOVED_TO = 0x00000080
IN_CREATE = 0x00000100
IN_DELETE_SELF = 0x00000400
IN_Q_OVERFLOW = 0x00004000
IN_IGNORED = 0x00008000
IN_ONLYDIR = 0x01000000
IN_ISDIR = 0x40000000
WATCH_MASK = (IN_ATTRIB | IN_CLOSE_WRITE | IN_MOVED_FROM | IN_MOVED_TO
              | IN_CREATE | IN_DELETE_SELF | IN_ONLYDIR)

OPEN_FLAGS = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC
DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
EVENT_HEAD = struct.Struct("iIII")

TREE, ENTRY = 2, 1


def log(msg):
    print(f"shared-folder-watch: {msg}", file=sys.stderr, flush=True)


class Node:
    __slots__ = ("parent", "name")

    def __init__(self, parent, name):
        self.parent = parent
        self.name = name


class Watcher:
    def __init__(self, root, gid, workers=4, debounce=0.2, max_wait=2.0,
                 rescan_interval=300.0, max_watches=None):
        self.root = root
        self.gid = gid
        self.debounce = debounce
        self.max_wait = max_wait
        self.rescan_interval = rescan_interval
        self.max_watches = max_watches
        self.n_workers = workers

        libc = ctypes.CDLL(None, use_errno=True)
        self._add = libc.inotify_add_watch
        self._rm = libc.inotify_rm_watch
        self.ifd = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        if self.ifd < 0:
            raise OSError(ctypes.get_errno(), "inotify_init1")
        self.wake_r, self.wake_w = os.pipe()

        self.lock = threading.RLock()
        self.cond = threading.Condition(self.lock)
        self.nodes = {}
        self.kids = {}
        self.root_wd = None
        self.moved_from = {}
        self.dirty = {}
        self.dirty_trees = set()
        self.first_dirty = 0.0
        self.last_event = 0.0
        self.pending = {}
        self.queue = collections.deque()
        self.inflight = set()
        self.again = {}
        self.stopping = False
        self.limited = False
        self.last_rescan = time.monotonic()
        self.last_activity = time.monotonic()
        self.visits = 0
        self.changes = 0
        self.threads = []

    # ---- inotify tree -------------------------------------------------

    def _add_watch(self, fd):
        if self.max_watches is not None and len(self.nodes) >= self.max_watches:
            raise OSError(errno.ENOSPC, "watch limit (injected)")
        wd = self._add(self.ifd, f"/proc/self/fd/{fd}".encode(), WATCH_MASK)
        if wd < 0:
            e = ctypes.get_errno()
            raise OSError(e, os.strerror(e))
        return wd

    def _register(self, wd, parent, name):
        node = self.nodes.get(wd)
        if node is None:
            node = self.nodes[wd] = Node(None, name)
        elif node.parent is not None and self.kids.get(node.parent, {}).get(node.name) == wd:
            del self.kids[node.parent][node.name]
        node.parent, node.name = parent, name
        if parent is not None:
            self.kids.setdefault(parent, {})[name] = wd

    def _find_wd(self, key):
        wd = self.root_wd
        if key:
            for comp in key.split("/"):
                wd = self.kids.get(wd, {}).get(comp)
                if wd is None:
                    return None
        return wd

    def _path_of(self, wd):
        comps = []
        while True:
            node = self.nodes.get(wd)
            if node is None:
                return None
            if node.parent is None:
                if wd != self.root_wd:
                    return None
                break
            comps.append(node.name)
            wd = node.parent
        return "/".join(reversed(comps))

    def _drop_subtree(self, wd):
        for child in list(self.kids.pop(wd, {}).values()):
            self._drop_subtree(child)
        if self.nodes.pop(wd, None) is not None:
            self._rm(self.ifd, wd)

    def _ensure_watch(self, key, fd):
        with self.lock:
            if self._find_wd(key) is not None:
                return
            parent = None
            if key:
                parent = self._find_wd(key.rpartition("/")[0])
                if parent is None:
                    return
        try:
            wd = self._add_watch(fd)
        except OSError as e:
            if e.errno == errno.ENOSPC:
                with self.lock:
                    if not self.limited:
                        log("inotify watch limit reached (ENOSPC); falling back to a periodic full rescan")
                    self.limited = True
            else:
                log(f"cannot watch {key or '/'}: {e}")
            return
        with self.lock:
            self._register(wd, parent, key.rpartition("/")[2])

    # ---- dirty map ----------------------------------------------------

    def _covered(self, key):
        while True:
            if key in self.dirty_trees:
                return True
            if not key:
                return False
            key = key.rpartition("/")[0]

    def mark(self, key, kind):
        with self.lock:
            now = time.monotonic()
            self.last_event = self.last_activity = now
            if self._covered(key):
                return
            if not self.dirty:
                self.first_dirty = now
            self.dirty[key] = max(self.dirty.get(key, 0), kind)
            if kind == TREE:
                self.dirty_trees.add(key)

    def _dispatch(self):
        with self.lock:
            if not self.dirty:
                return
            now = time.monotonic()
            if now - self.last_event < self.debounce and now - self.first_dirty < self.max_wait:
                return
            trees = self.dirty_trees
            for key, kind in self.dirty.items():
                if key and self._covered_strict(key, trees):
                    continue
                self._submit(key, kind)
            self.dirty = {}
            self.dirty_trees = set()

    @staticmethod
    def _covered_strict(key, trees):
        key = key.rpartition("/")[0]
        while True:
            if key in trees:
                return True
            if not key:
                return False
            key = key.rpartition("/")[0]

    # ---- work queue ---------------------------------------------------

    def _enqueue(self, key, kind):
        if key in self.pending:
            self.pending[key] = max(self.pending[key], kind)
            return
        self.pending[key] = kind
        self.queue.append(key)
        self.cond.notify()

    def _submit(self, key, kind):
        if key in self.inflight:
            self.again[key] = max(self.again.get(key, 0), kind)
        else:
            self._enqueue(key, kind)

    def submit(self, key, kind):
        with self.lock:
            self._submit(key, kind)

    def _worker(self):
        while True:
            with self.cond:
                while not self.queue and not self.stopping:
                    self.cond.wait()
                if self.stopping:
                    return
                key = self.queue.popleft()
                kind = self.pending.pop(key)
                self.inflight.add(key)
            try:
                self._process(key, kind)
            except Exception as e:
                log(f"error while processing {key or '/'}: {e!r}")
            finally:
                with self.cond:
                    self.inflight.discard(key)
                    again = self.again.pop(key, None)
                    if again:
                        self._enqueue(key, again)
                    self.last_activity = time.monotonic()

    # ---- per-path work ------------------------------------------------

    def _wanted_mode(self, st):
        mode = stat.S_IMODE(st.st_mode)
        if stat.S_ISDIR(st.st_mode) or mode & 0o111:
            return mode | 0o070
        return mode | 0o060

    def _differs(self, st):
        return st.st_gid != self.gid or self._wanted_mode(st) != stat.S_IMODE(st.st_mode)

    def _apply(self, fd):
        st = os.fstat(fd)
        if stat.S_ISLNK(st.st_mode) or not self._differs(st):
            return st
        if st.st_gid != self.gid:
            os.fchown(fd, -1, self.gid)
        want = self._wanted_mode(st)
        if want != stat.S_IMODE(st.st_mode):
            os.fchmod(fd, want)
        with self.lock:
            self.changes += 1
        return st

    def _open_dir(self, key):
        fd = os.open(self.root, DIR_FLAGS)
        try:
            if key:
                for comp in key.split("/"):
                    nxt = os.open(comp, DIR_FLAGS, dir_fd=fd)
                    os.close(fd)
                    fd = nxt
        except BaseException:
            os.close(fd)
            raise
        return fd

    def _process(self, key, kind):
        try:
            if kind == TREE:
                self._process_tree(key)
            else:
                self._process_entry(key)
        except FileNotFoundError:
            pass
        except OSError as e:
            if e.errno not in (errno.ENOTDIR, errno.ELOOP, errno.EACCES, errno.EPERM, errno.ENXIO):
                log(f"{key or '/'}: {e}")

    def _process_entry(self, key):
        with self.lock:
            self.visits += 1
        if not key:
            fd = os.open(self.root, DIR_FLAGS)
        else:
            parent_key, _, name = key.rpartition("/")
            pfd = self._open_dir(parent_key)
            try:
                fd = os.open(name, OPEN_FLAGS, dir_fd=pfd)
            finally:
                os.close(pfd)
        try:
            st = self._apply(fd)
            if stat.S_ISDIR(st.st_mode):
                with self.lock:
                    watched = self._find_wd(key) is not None
                if not watched:
                    self.submit(key, TREE)
        finally:
            os.close(fd)

    def _process_tree(self, key):
        try:
            fd = self._open_dir(key)
        except NotADirectoryError:
            self._process_entry(key)
            return
        try:
            self._ensure_watch(key, fd)
            with self.lock:
                self.visits += 1
            self._apply(fd)
            with os.scandir(fd) as it:
                for entry in it:
                    try:
                        st = entry.stat(follow_symlinks=False)
                    except FileNotFoundError:
                        continue
                    child = f"{key}/{entry.name}" if key else entry.name
                    if stat.S_ISDIR(st.st_mode):
                        self.submit(child, TREE)
                        continue
                    with self.lock:
                        self.visits += 1
                    if stat.S_ISLNK(st.st_mode) or not self._differs(st):
                        continue
                    try:
                        cfd = os.open(entry.name, OPEN_FLAGS, dir_fd=fd)
                    except OSError:
                        continue
                    try:
                        self._apply(cfd)
                    except FileNotFoundError:
                        pass
                    finally:
                        os.close(cfd)
        finally:
            os.close(fd)

    # ---- events -------------------------------------------------------

    def handle_event(self, wd, mask, cookie, name):
        if mask & IN_Q_OVERFLOW:
            log("inotify queue overflow; rescanning the whole folder")
            self.mark("", TREE)
            return
        with self.lock:
            if mask & IN_IGNORED:
                node = self.nodes.pop(wd, None)
                self.kids.pop(wd, None)
                if node is not None and node.parent is not None:
                    siblings = self.kids.get(node.parent, {})
                    if siblings.get(node.name) == wd:
                        del siblings[node.name]
                return
            base = self._path_of(wd)
            if base is None:
                return
            isdir = bool(mask & IN_ISDIR)
            if not name:
                if mask & IN_ATTRIB:
                    self.mark(base, ENTRY)
                return
            key = f"{base}/{name}" if base else name
            if isdir and mask & IN_MOVED_FROM:
                child = self.kids.get(wd, {}).pop(name, None)
                if child is not None:
                    self.nodes[child].parent = None
                    self.moved_from[cookie] = (child, time.monotonic())
                return
            if mask & IN_MOVED_FROM:
                return
            if isdir and mask & IN_MOVED_TO:
                hit = self.moved_from.pop(cookie, None)
                if hit is not None and hit[0] in self.nodes:
                    self._register(hit[0], wd, name)
                    self.mark(key, ENTRY)
                else:
                    self.mark(key, TREE)
                return
            if isdir and mask & IN_CREATE:
                self.mark(key, TREE)
                return
            if mask & (IN_CREATE | IN_MOVED_TO | IN_CLOSE_WRITE | IN_ATTRIB):
                self.mark(key, ENTRY)

    def _read_events(self):
        while True:
            # Read and mark under one lock: a consumed but unmarked batch would
            # look idle to wait_idle().
            with self.lock:
                try:
                    buf = os.read(self.ifd, 65536)
                except BlockingIOError:
                    return
                pos = 0
                while pos < len(buf):
                    wd, mask, cookie, length = EVENT_HEAD.unpack_from(buf, pos)
                    pos += EVENT_HEAD.size
                    raw = buf[pos:pos + length].split(b"\0", 1)[0]
                    pos += length
                    self.handle_event(wd, mask, cookie, os.fsdecode(raw))

    def _expire_moves(self):
        with self.lock:
            if not self.moved_from:
                return
            now = time.monotonic()
            for cookie, (wd, ts) in list(self.moved_from.items()):
                if now - ts > 0.5:
                    del self.moved_from[cookie]
                    if wd in self.nodes and self.nodes[wd].parent is None:
                        self._drop_subtree(wd)

    # ---- lifecycle ----------------------------------------------------

    def _timeout(self):
        with self.lock:
            t = 1.0
            if self.dirty:
                now = time.monotonic()
                t = min(t, max(0.0, self.debounce - (now - self.last_event)),
                        max(0.0, self.max_wait - (now - self.first_dirty)))
            if self.moved_from:
                t = min(t, 0.1)
            return max(t, 0.005)

    def start(self):
        fd = os.open(self.root, DIR_FLAGS)
        try:
            wd = self._add_watch(fd)
        finally:
            os.close(fd)
        with self.lock:
            self._register(wd, None, "")
            self.root_wd = wd
        for _ in range(self.n_workers):
            t = threading.Thread(target=self._worker, daemon=True)
            t.start()
            self.threads.append(t)
        self.mark("", TREE)
        t = threading.Thread(target=self._loop, daemon=True)
        t.start()
        self.threads.append(t)

    def _loop(self):
        while not self.stopping:
            ready, _, _ = select.select([self.ifd, self.wake_r], [], [], self._timeout())
            if self.wake_r in ready:
                return
            if self.ifd in ready:
                self._read_events()
            self._expire_moves()
            self._dispatch()
            now = time.monotonic()
            if self.limited and now - self.last_rescan >= self.rescan_interval:
                self.last_rescan = now
                self.mark("", TREE)

    def stop(self):
        with self.cond:
            self.stopping = True
            self.cond.notify_all()
        os.write(self.wake_w, b"x")
        for t in self.threads:
            t.join(timeout=5)

    def wait_idle(self, timeout=30.0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            with self.lock:
                readable, _, _ = select.select([self.ifd], [], [], 0)
                busy = (readable or self.dirty or self.pending or self.inflight
                        or self.again or self.moved_from)
                quiet = time.monotonic() - self.last_activity > 2 * self.debounce
            if not busy and quiet:
                return True
            time.sleep(0.02)
        return False


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("root")
    ap.add_argument("group")
    ap.add_argument("--gid", type=int, help="use this gid instead of looking the group up")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--debounce", type=float, default=0.2)
    ap.add_argument("--rescan-interval", type=float, default=300.0)
    args = ap.parse_args(argv)
    gid = args.gid if args.gid is not None else grp.getgrnam(args.group).gr_gid
    w = Watcher(args.root, gid, workers=args.workers, debounce=args.debounce,
                rescan_interval=args.rescan_interval)
    done = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: done.set())
    w.start()
    done.wait()
    w.stop()


if __name__ == "__main__":
    main()
