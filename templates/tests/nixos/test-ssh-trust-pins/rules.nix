{ lib }:
rec {
  lines = text: lib.filter (l: lib.trim l != "") (lib.splitString "\n" text);
  fields = l: lib.filter (f: f != "") (lib.splitString " " (lib.trim l));

  parseExtra = text:
    let
      step = acc: raw:
        let
          l = lib.trim raw;
          f = fields l;
        in
        if l == "" || lib.hasPrefix "#" l then acc
        else if lib.head f == "Host" then acc // { cur = lib.concatStringsSep " " (lib.tail f); hosts = acc.hosts // { ${lib.concatStringsSep " " (lib.tail f)} = { }; }; }
        else acc // { hosts = acc.hosts // { ${acc.cur} = acc.hosts.${acc.cur} // { ${lib.head f} = lib.concatStringsSep " " (lib.tail f); }; }; };
    in
    (lib.foldl' step { cur = ""; hosts = { }; } (lib.splitString "\n" text)).hosts;

  plain = v: removeAttrs (v.data or v) [ "header" ];

  show = builtins.toJSON;
  expect = name: ok: detail: if ok then "ok" else "FAIL: ${name}: ${detail}";

  noComments = text: lib.concatStringsSep "\n" (lib.filter (l: !(lib.hasPrefix "#" (lib.trim l))) (lib.splitString "\n" text));

  pinOk = { nas, pinOf }: c:
    let p = pinOf c; in
    lib.hasPrefix "ssh-ed25519 " p.publicKey && p.publicKey == nas.hostKey
    && builtins.elem nas.host p.hostNames && builtins.elem nas.tailnetIp p.hostNames;
  borgTrustOk = { nas, borgText }: c: pin:
    let
      b = builtins.fromJSON (borgText c);
      cmd = b.ssh_command or "";
      hostOf = path: lib.last (lib.splitString "@" (lib.head (lib.splitString "/" (lib.removePrefix "ssh://" path))));
    in
    b.repositories != [ ]
    && lib.all (r: lib.hasPrefix "ssh://${nas.user}@${nas.host}/" r.path && builtins.elem (hostOf r.path) pin.hostNames) b.repositories
    && lib.hasInfix "IdentitiesOnly=yes" cmd
    && !(lib.hasInfix "StrictHostKeyChecking" cmd) && !(lib.hasInfix "accept-new" cmd);
  sshfsTrustOk = { sshfsScript }: c: pin:
    let code = noComments (sshfsScript c); in
    lib.hasInfix "sshfs " code
    && lib.any (h: lib.hasInfix "@${h}:" code) pin.hostNames
    && !(lib.hasInfix "StrictHostKeyChecking" code) && !(lib.hasInfix "accept-new" code);

  gitFailures = { user, dHm }: c:
    let
      home = c.users.users.${user}.home;
      hm = dHm c;
      ini = hm.programs.git.iniContent;
      gs = hm.programs.git.settings;
      school = lib.filter (i: i.condition == "gitdir:~/school-workspace/**") hm.programs.git.includes;
      su = if school == [ ] then { } else (lib.head school).contents.user;
      schoolEmail = su.email or "";
      schoolKey = su.signingKey or su.signingkey or "";
      baseKey = ini.user.signingKey or "";
      signerLines = lines ((hm.home.file.".ssh/allowed_signers" or { }).text or "");
      signerFields = map fields signerLines;
      principals = map lib.head signerFields;
      sshDir = "${home}/.ssh/";
    in
    lib.optional ((ini.gpg.format or "") != "ssh") "gpg.format is not ssh"
    ++ lib.optional ((ini.commit.gpgSign or false) != true) "commit.gpgSign is not true"
    ++ lib.optional ((ini.tag.gpgSign or false) != true) "tag.gpgSign is not true"
    ++ lib.optional (!(lib.hasPrefix sshDir baseKey)) "user.signingKey '${baseKey}' is not under ${sshDir}"
    ++ lib.optional ((ini.gpg.ssh.allowedSignersFile or "") != "${sshDir}allowed_signers") "allowedSignersFile is '${ini.gpg.ssh.allowedSignersFile or "unset"}'"
    ++ lib.optional (builtins.length school != 1) "expected exactly one gitdir:~/school-workspace/** include, got ${toString (builtins.length school)}"
    ++ lib.optional (schoolEmail == "" || schoolEmail == (ini.user.email or "")) "school include email '${schoolEmail}' empty or equal to the base email"
    ++ lib.optional (!(lib.hasPrefix sshDir schoolKey) || schoolKey == baseKey) "school include signing key '${schoolKey}' not under ${sshDir} or equal to the base key"
    ++ lib.optional (signerLines == [ ] || lib.any (f: builtins.length f != 3 || lib.elemAt f 1 != "ssh-ed25519") signerFields) "allowed_signers lines are not '<principal> ssh-ed25519 <key>': ${show signerLines}"
    ++ lib.optional (principals == [ ] || lib.head principals != (ini.user.email or "")) "first allowed_signers principal is not the git user.email"
    ++ lib.optional (!(builtins.elem schoolEmail principals)) "school principal missing from allowed_signers"
    ++ lib.optional (hm.programs.git.signing.key != null || gs.user ? signingkey) "signing.key or lowercase user.signingkey is set (single source: git-ssh-signing)";

  identityOk = email: signers:
    let principals = map (l: lib.head (fields l)) (lines signers); in
    email != "" && principals != [ ] && lib.head principals == email;
}
