# Docker

Docker runs the same CLI without a Perl install, which also suits a project that
wants to carry karr without a Perl dependency.

| Image | Runs as |
|---|---|
| `raudssus/karr:latest` | the owner of the mounted `/work`, so host files never become root's |
| `raudssus/karr:user` | the fixed user `1000:1000` |

```bash
docker run --rm -it -w /work -v "$(pwd):/work" raudssus/karr:latest --help
```

## Alias

```bash
alias karr='docker run --rm -it \
  -w /work \
  -e HOME=/home/karr \
  -v "$(pwd):/work" \
  -v "$HOME/.gitconfig:/home/karr/.gitconfig:ro" \
  -v "$HOME/.ssh:/home/karr/.ssh:ro" \
  -v "$HOME/.claude:/home/karr/.claude" \
  -v "$HOME/.codex:/home/karr/.codex" \
  -v "$HOME/.cursor:/home/karr/.cursor" \
  raudssus/karr:latest'
```

The three agent mounts are for `karr skill install --global`.

## SSH remotes

The `.ssh` mount is what makes an `ssh://` remote work: inside the container
`ssh` and libgit2 look for keys and `known_hosts` under `/home/karr`.

The image ships a current OpenSSH, which can refuse an old `~/.ssh/config`
(`Bad key types '+ssh-dss'`). To skip the config and keep the host keys, add:

```
-e GIT_SSH_COMMAND="ssh -F /dev/null -o UserKnownHostsFile=/home/karr/.ssh/known_hosts"
```

For a key with a passphrase, forward the agent. `docker run` rejects the mount
when no agent runs, so use a function instead of an alias:

```bash
karr() {
  local ssh_agent=()
  [ -n "$SSH_AUTH_SOCK" ] && ssh_agent=(-v "$SSH_AUTH_SOCK:$SSH_AUTH_SOCK" -e SSH_AUTH_SOCK)
  docker run --rm -it -w /work -e HOME=/home/karr \
    -v "$(pwd):/work" \
    -v "$HOME/.gitconfig:/home/karr/.gitconfig:ro" \
    -v "$HOME/.ssh:/home/karr/.ssh:ro" \
    "${ssh_agent[@]}" raudssus/karr:latest "$@"
}
```

## Your own fixed-user image

From a checkout:

```bash
docker build --target runtime-user \
  --build-arg KARR_UID=1010 --build-arg KARR_GID=1010 \
  -t karr:user1010 .
```

From an unpacked CPAN tarball add `--build-arg KARR_SRC=built`.
