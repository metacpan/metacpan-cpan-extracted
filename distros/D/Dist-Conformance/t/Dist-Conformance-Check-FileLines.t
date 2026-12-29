#!perl
use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Test2::V0;
use Test2::Plugin::NoWarnings;
use FindBin::libs;

use Fixture();
use Dist::Conformance::Check::FileLines();
use Dist::Conformance::Snapshot::Directory();

my %CONFIG = ( file => '.gitignore', lines => [ '.claude/worktrees/', '/blib/' ], preamble => "# Not part of the distribution.\n" );

sub lines    (%config)          { return Fixture::make_check( Dist::Conformance::Check::FileLines::, { %CONFIG, %config } ) }
sub check_of ( $root, %config ) { return [ lines(%config)->check( Dist::Conformance::Snapshot::Directory->new( root => $root ) ) ] }

subtest check => sub {
    is( check_of( Fixture::checkout() ), [ 'fail', '.gitignore is missing' ], 'a missing file fails' );
    is( check_of( Fixture::checkout( '.gitignore' => "*.swp\n" ) ),                        [ 'fail', '.gitignore lacks .claude/worktrees/, /blib/' ], 'every line that it lacks, in the order of the flavor' );
    is( check_of( Fixture::checkout( '.gitignore' => "/blib/\n# .claude/worktrees/\n" ) ), [ 'fail', '.gitignore lacks .claude/worktrees/' ],         'a line in a comment is not the line' );
    is( check_of( Fixture::checkout( '.gitignore' => "x.claude/worktrees/\n/blib/\n" ) ),  [ 'fail', '.gitignore lacks .claude/worktrees/' ],         'nor is a line that only contains it' );
    is( check_of( Fixture::checkout( '.gitignore' => "/blib/  \r\n.claude/worktrees/" ) ), [ 'pass', '.gitignore has every line' ],                   'a line passes with trailing white space, a CRLF, or no newline at the end' );
    like( dies { lines( lines => [] ) },       qr{/lines:\ Not\ enough\ items}, 'lines must name at least one' );
    like( dies { lines( lines => ["a\nb"] ) }, qr{/lines/0:},                   'and a line has no newline in it' );
};

subtest update => sub {
    my $root   = Fixture::checkout( '.gitignore' => "*.swp\n/blib/" );
    my $update = Fixture::run_update( lines(), $root );
    is( $update->changes,                               [ { action => 'replace', path => '.gitignore' } ],                        'a file that lacks a line is rewritten' );
    is( $root->child('.gitignore')->slurp,              "*.swp\n/blib/\n\n# Not part of the distribution.\n.claude/worktrees/\n", 'with what it had, then the preamble and the lines that it lacked' );
    is( Fixture::run_update( lines(), $root )->changes, [],                                                                       'and a second update has nothing to do' );

    $root = Fixture::checkout( '.gitignore' => "*.swp\n" );
    Fixture::run_update( Fixture::make_check( Dist::Conformance::Check::FileLines::, { file => $CONFIG{file}, lines => $CONFIG{lines} } ), $root );
    is( $root->child('.gitignore')->slurp, "*.swp\n\n.claude/worktrees/\n/blib/\n", 'without a preamble, the lines alone' );

    $root   = Fixture::checkout();
    $update = Fixture::run_update( lines(), $root );
    is( $update->changes,                  [ { action => 'create', path => '.gitignore' } ],                'a missing file is created' );
    is( $root->child('.gitignore')->slurp, "# Not part of the distribution.\n.claude/worktrees/\n/blib/\n", 'with the preamble and the lines' );
};

subtest 'update: a dry run' => sub {
    my $root   = Fixture::checkout( '.gitignore' => "*.swp\n" );
    my $before = Fixture::tree_of($root);
    my $update = Fixture::run_update( lines(), $root, 1 );
    is( $update->changes,        [ { action => 'replace', path => '.gitignore' } ], 'says what it would write' );
    is( Fixture::tree_of($root), $before,                                           'and changes nothing on disk' );
};

done_testing;
