# Git::Libgit2 and Git::Native need 5.020; karr's own code needs nothing newer.
requires 'perl', '5.020';

# Not used directly -- Git::Libgit2 loads the C library through it. Pinned so
# an install cannot land on libgit2 < 1.9.3, where the ssh transport loops
# forever against a peer that accepts the connection and then stays silent:
# libssh2 does its own reads and no libgit2 timeout option reaches that loop,
# so KARR_TRANSPORT_TIMEOUT cannot bound it either (#174, fixed upstream by
# libgit2 PR #7165). Since 0.002 the pkg-config floor is 1.9.3, so a
# distribution lib below the fix falls through to the bundled source build.
requires 'Alien::Libgit2', '0.004';
requires 'Carp';
requires 'Digest::MD5';
requires 'Encode';
requires 'Exporter';
requires 'Fcntl';
requires 'File::ShareDir';
requires 'Git::Libgit2', '0.009';
requires 'Git::Native', '0.007';
requires 'IO::Handle';
requires 'IO::Select';
requires 'IPC::Open3';
# 1.004 added the true()/false() functions Task.pm calls.
requires 'JSON::MaybeXS', '1.004';
# bin/karr resolves the command class from argv before MooX::Cmd dispatches
# (ticket #256), which is the runtime-plugin case use_module exists for.
requires 'Module::Runtime';
requires 'Moo';
requires 'MooX::Cmd', '1.002';
requires 'MooX::Options';
# 0.065 added visit().
requires 'Path::Tiny', '0.065';
requires 'POSIX';
requires 'Scalar::Util';
requires 'Sys::Hostname';
requires 'Term::ANSIColor';
requires 'Time::HiRes';
requires 'Time::Piece';
requires 'Try::Tiny';
# 0.67 added $YAML::XS::Boolean, which keeps booleans boolean in a card.
requires 'YAML::XS', '0.67';
suggests 'Term::Size::Any';

on test => sub {
    requires 'Cwd';
    requires 'File::Basename';
    requires 'File::Find';
    requires 'File::Path';
    requires 'File::Spec';
    requires 'File::Temp';
    requires 'FindBin';
    requires 'IO::Socket::INET';
    # t/124-source-ascii-only.t classifies every token in lib/ and bin/ so that
    # POD and comments stay exempt; a regex over lines cannot tell a `#` opening
    # a comment from one inside a string.
    requires 'PPI';
    requires 'Role::Tiny';
    requires 'Symbol';
    requires 'Test::More';
};
