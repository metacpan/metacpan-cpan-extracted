#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Path::Tiny;
use Archive::Tar;

use Dist::Zilla::Plugin::Docker::API::Client;

# Below the seam: the build context handed to the engine must keep what
# Dist::Zilla wrote into the build root -- modes, symlinks, dotfiles and
# empty directories. Calls _create_tar directly.

my $ctx = Path::Tiny->tempdir;
$ctx->child('Dockerfile')->spew_raw("FROM scratch\n");
$ctx->child('bin')->mkpath;
my $exe = $ctx->child('bin', 'entry.sh');
$exe->spew_raw("#!/bin/sh\necho hi\n");
chmod 0755, "$exe";
$ctx->child('.dockerignore')->spew_raw("x\n");
$ctx->child('empty')->mkpath;

# Windows without the right to create symbolic links (the default there) and
# file systems without them cannot make the symlinks: those checks are skipped.
# perl before 5.34 on Windows has no symlink() at all and dies instead of
# returning false, hence the eval.
my $symlink_skip;
my $linked = eval { symlink 'bin/entry.sh', $ctx->child('link.sh')->stringify };
if (!defined $linked) {
    $symlink_skip = 'this perl has no symlink(): '.($@ =~ s/ at .*//sr);
}
elsif ($linked) {
    symlink 'does/not/exist', $ctx->child('dangling')->stringify
        or $symlink_skip = "cannot create a symlink: $!";
    symlink 'does\not\exist', $ctx->child('backslash')->stringify
        or $symlink_skip = "cannot create a symlink: $!";
}
else {
    $symlink_skip = "cannot create a symlink: $!";
}

my $client = Dist::Zilla::Plugin::Docker::API::Client->new(
    logger       => sub {},
    logger_fatal => sub { die @_ },
);

sub tar_entries {
    my ($tarref) = @_;
    open my $fh, '<', $tarref or die $!;
    my $tar = Archive::Tar->new($fh);
    return map { my $n = $_->full_path; $n =~ s{/\z}{}; ($n => $_) } $tar->get_files;
}

my %entry = tar_entries($client->_create_tar("$ctx"));

ok $entry{'Dockerfile'}, 'Dockerfile is in the context';
ok $entry{'.dockerignore'}, 'top-level dotfile is kept';

ok $entry{'bin/entry.sh'}, 'nested executable is in the context';
SKIP: {
    skip 'no execute bit in the mode on Windows', 1 if $^O eq 'MSWin32';
    is sprintf('%04o', $entry{'bin/entry.sh'}->mode & 07777), '0755',
        'executable keeps its mode';
}
ok !$entry{'bin/entry.sh'}->is_symlink, 'executable is a regular file';
is $entry{'bin/entry.sh'}->get_content, "#!/bin/sh\necho hi\n", 'content intact';

SKIP: {
    skip $symlink_skip, 7 if $symlink_skip;

    ok $entry{'link.sh'}, 'symlink is in the context';
    ok $entry{'link.sh'}->is_symlink, 'symlink is stored as a symlink entry';
    is $entry{'link.sh'}->linkname, 'bin/entry.sh', 'symlink keeps its target';

    ok $entry{'dangling'}, 'dangling symlink is in the context';
    ok $entry{'dangling'}->is_symlink, 'dangling symlink is a symlink entry';
    is $entry{'dangling'}->linkname, 'does/not/exist', 'dangling symlink keeps its target';

    # readlink on Windows answers with '\' between the components; the tar
    # carries '/'. Read here as Windows reads it, on any platform.
    my %win = do { local $^O = 'MSWin32'; tar_entries($client->_create_tar("$ctx")) };
    is $win{'backslash'}->linkname, 'does/not/exist',
        'a link target read on Windows is stored with / between the components';
}

SKIP: {
    skip $symlink_skip, 1 if $symlink_skip;
    skip 'a backslash is a path separator on Windows', 1 if $^O eq 'MSWin32';
    is $entry{'backslash'}->linkname, 'does\not\exist',
        'a backslash outside Windows is part of the file name and stays';
}

ok $entry{'empty'}, 'empty directory is in the context';
ok $entry{'empty'}->is_dir, 'empty directory is a directory entry';

done_testing;
