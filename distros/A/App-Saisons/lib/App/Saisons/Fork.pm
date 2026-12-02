package App::Saisons::Fork;
use strict;
use warnings;
use App::Saisons ();
use App::Saisons::Transfer ();
use Digest::SHA ();
use Encode ();
use IPC::Open3 ();

# Where saisons remembers which session a fork came from, for agents that
# keep no such link themselves: { fork id => original id }
sub forks_file { "$ENV{HOME}/.config/saisons/forks.json" }

sub forks {
    my $file = forks_file();
    my ($forks) = App::Saisons::cached_parse($file, sub { App::Saisons::Transfer::read_json($file) // {} });
    return $forks // {};
}

sub record {
    my ($fork_id, $original_id) = @_;
    my $forks = App::Saisons::Transfer::read_json(forks_file()) // {};
    $forks->{$fork_id} = $original_id;
    App::Saisons::Transfer::write_json(forks_file(), $forks);
    App::Saisons::forget_parse(forks_file());
}

# A short fingerprint of a session's messages, to tell apart sessions that
# share a title
sub checksum {
    my ($session) = @_;
    my $text = join "\0", map { "$_->{role}\0$_->{text}" } $session->{_adapter}->load_messages($session);
    return substr Digest::SHA::sha1_hex(Encode::encode('UTF-8', $text)), 0, 8;
}

# The top folder of the git repo $dir is in, or undef
sub git_root {
    my ($dir) = @_;
    return undef unless -d $dir;
    my $root = _quiet('git', '-C', $dir, 'rev-parse', '--show-toplevel');
    return defined $root && length $root ? $root : undef;
}

# Creates $dir as a worktree of $repo on the new branch $branch
sub add_worktree {
    my ($repo, $dir, $branch) = @_;
    my ($ok, $out) = _run('git', '-C', $repo, 'worktree', 'add', '-b', $branch, $dir);
    die "git worktree add failed: $out\n" unless $ok;
}

# Runs a command; returns (ok, its output with stderr)
sub _run {
    my (@cmd) = @_;
    # open3 runs @cmd without a shell, also on Windows, and dies when it
    # cannot start it; an undef error handle merges stderr into stdout
    my ($in, $out);
    my $pid = eval { IPC::Open3::open3($in, $out, undef, @cmd) };
    unless ($pid) { (my $err = $@) =~ s/ at .*//s; return (0, "Cannot run $cmd[0]: $err") }
    close $in;
    my $text = do { local $/; <$out> } // '';
    close $out;
    waitpid $pid, 0;
    chomp $text;
    return ($? == 0, $text);
}

sub _quiet {
    my ($ok, $out) = _run(@_);
    return $ok ? $out : undef;
}

1;
