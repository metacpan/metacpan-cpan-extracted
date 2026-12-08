#!/bin/sh
# large-subset-isolated.sh (post-0.14): a corpus tool that runs samples (large-subset-runcompare.pl, -threeway.pl,
# -builtins.pl) in namespaces of its own, so that several such tools run at once on one machine without meeting
# (make -j N with doc/corpus.mk), and with what a serial run has:
#   - no network (as the unshare -n before it);
#   - process ids of its own: the tools kill every process of their run's user (rc0..rc3, rc9) after each run, and
#     would otherwise kill another tool's runs under the same user.  Process 1 of the namespace is a small reaper that
#     runs COMMAND as its child and reaps every process that ends: the orphans of the runs are its children, and a
#     zombie of rcK would keep the runner's wait for the run's processes (-after) going to its end, 5 s, and mark the
#     record "after: killed";
#   - BASE (the runner's -base) of its own: a fresh directory, bound at the same path, so that the paths the records
#     show stay the same (the runner removes and makes BASE/dist, BASE/bin, ... at its start, and BASE/wK for every
#     run); it lies in /root/.corpus-isolated (every run hides /root: X86) and is removed at the end;
#   - /var/tmp and /dev/shm of its own, empty at the start: the runs of one tool meet there as before (one run after
#     another), but no run of another tool, nor what earlier tools left.
# Usage (as root): sh large-subset-isolated.sh BASE|- COMMAND [ARG...]    (-: no BASE, e.g. for -threeway and -builtins,
# whose work directories lie in /var/tmp)
# Its status is COMMAND's.
set -e
base=$1; shift
test "`id -u`" = 0 || { echo "$0: run as root" >&2; exit 1; }
d=
if test "$base" != -; then
  mkdir -p /root/.corpus-isolated "$base"
  for o in /root/.corpus-isolated/*.*; do   # what a killed one left (named by its process id)
    test -d "$o" || continue; p=${o##*/}; p=${p%%.*}; kill -0 "$p" 2> /dev/null || rm -rf -- "$o"; done
  d=`mktemp -d /root/.corpus-isolated/$$.XXXXXX`; chmod 0755 "$d"
  trap 'rm -rf -- "$d"; exit 130' INT TERM HUP
fi
rc=0
unshare --net --mount --pid --fork --mount-proc --propagation private sh -c '
  set -e; d=$1; base=$2; shift 2
  mount -t tmpfs -o mode=1777 none /var/tmp
  mount -t tmpfs -o mode=1777 none /dev/shm
  if test -n "$d"; then mkdir -p "$base"; mount --bind "$d" "$base"; fi
  exec perl -e '"'"'my $p = fork // die "fork: $!\n"; unless ($p) { exec @ARGV; die "$ARGV[0]: $!\n" }
    my $st = 0; while ((my $w = waitpid -1, 0) > 0) { $st = $? if $w == $p } exit($st & 127 ? 128 + ($st & 127) : $st >> 8)'"'"' "$@"' sh "$d" "$base" "$@" || rc=$?
if test -n "$d"; then rm -rf -- "$d"; fi
exit $rc
