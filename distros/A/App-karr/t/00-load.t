#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# Every module compiles, and the scripts carry the version.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 00-load.t
# =========================================================================
{
    package K402::T00;
    use Test::More;
    local %ENV = %ENV;

use Test::More;

# App::karr::Foundation pulls its own submodules in, so they compile with it.
# App::karr::Foundation::ChainStore and ::Questions stay listed separately: the
# foundation loads both, but they are the two submodules with a life outside the
# foundation object -- a planner uses the chain store on its own, and anything
# that answers a question (a chat bridge, the coordination agent) uses the
# mailbox on its own -- so they are compiled on their own here.
my @modules = qw(
  App::karr
  App::karr::Task
  App::karr::Config
  App::karr::Error
  App::karr::BoardStore
  App::karr::CrossBoard
  App::karr::Role::BoardAccess
  App::karr::Role::Output
  App::karr::Role::CompactOutput
  App::karr::Role::DependencyArgs
  App::karr::Role::DependencyCheck
  App::karr::Cmd::Init
  App::karr::Cmd::Create
  App::karr::Cmd::List
  App::karr::Cmd::Show
  App::karr::Cmd::Move
  App::karr::Cmd::Edit
  App::karr::Cmd::Delete
  App::karr::Cmd::Board
  App::karr::Cmd::Pick
  App::karr::Cmd::Unlock
  App::karr::Cmd::Archive
  App::karr::Cmd::Handoff
  App::karr::Cmd::Needs
  App::karr::Cmd::Destroy
  App::karr::Cmd::AgentName
  App::karr::Cmd::Config
  App::karr::Cmd::Context
  App::karr::Cmd::Backup
  App::karr::Cmd::Restore
  App::karr::Cmd::Skill
  App::karr::Cmd::Log
  App::karr::Cmd::SetRefs
  App::karr::Cmd::GetRefs
  App::karr::Foundation
  App::karr::Foundation::ChainStore
  App::karr::Foundation::Questions
);

for my $mod (@modules) {
  use_ok($mod);
}
}

# =========================================================================
# 67-bin-version.t
# =========================================================================
{
    package K402::T67;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use App::karr;

# The executables in bin/ must each carry their own `our $VERSION`, in sync
# with the main module.
#
# It is not enough that PodWeaver puts a `=head1 VERSION` into the woven POD --
# that section is generated from $zilla->version and says nothing about the
# code. Without a literal `our $VERSION = '...';` line the installed executable
# is versionless.
#
# This line is also what keeps itself current: RewriteVersion::Transitional and
# BumpVersionAfterRelease only ever *rewrite* an existing assignment (their
# assign_re requires one). Their insert fallback runs through PkgVersion, which
# needs a `package` statement -- these scripts have none, so nothing would ever
# be inserted here. Delete the line and no future release puts it back.

for my $script ( 'bin/karr', 'bin/karr-foundation' ) {
    ok( -f $script, "$script exists" ) or next;

    open my $fh, '<', $script or die "Could not open $script: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    my ($bin_version) = $content =~ /^our \$VERSION = '([^']+)';/m;

    ok( defined $bin_version, "$script declares our \$VERSION" )
        or next;

    is( $bin_version, $App::karr::VERSION,
        "$script \$VERSION ($bin_version) matches App::karr ($App::karr::VERSION)" );
}
}

done_testing;
