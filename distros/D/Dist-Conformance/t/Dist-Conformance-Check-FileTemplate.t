#!perl
use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Test2::V0;
use Test2::Plugin::NoWarnings;
use FindBin::libs;

use Fixture();
use Dist::Conformance::Check::FileTemplate();
use Dist::Conformance::Snapshot::Directory();

my %CONFIG  = ( file => 'prereqs.yml', template => 'templates/prereqs.yml' );
my $WRITTEN = "runtime:\n  requires:\n    perl: '5.040'\n";

sub file_template (%config)          { return Fixture::make_check( Dist::Conformance::Check::FileTemplate::, { %CONFIG, %config }, PERL_FLOOR => '5.040' ) }
sub check_of      ( $root, %config ) { return [ file_template(%config)->check( Dist::Conformance::Snapshot::Directory->new( root => $root ) ) ] }

subtest check => sub {
    is( check_of( Fixture::checkout() ), [ 'fail', 'prereqs.yml is missing' ], 'a missing file fails' );
    is( check_of( Fixture::checkout( 'prereqs.yml' => $WRITTEN ) ),                              [ 'pass', 'prereqs.yml is templates/prereqs.yml' ],           'a file that is the template, with the variables filled in, passes' );
    is( check_of( Fixture::checkout( 'prereqs.yml' => "$WRITTEN\n" ) ),                          [ 'fail', 'prereqs.yml differs from templates/prereqs.yml' ], 'a file with one byte more fails' );
    is( check_of( Fixture::checkout( 'prereqs.yml' => $WRITTEN =~ s/5\.040/{{PERL_FLOOR}}/r ) ), [ 'fail', 'prereqs.yml differs from templates/prereqs.yml' ], 'and so does the template with its placeholders' );
    like( dies { file_template( template => undef ) }, qr{/template:}, 'the template is required' );
};

subtest 'check: a placeholder that no variable fills' => sub {
    my $check = Fixture::make_check( Dist::Conformance::Check::FileTemplate::, \%CONFIG );
    is(
        [ $check->check( Dist::Conformance::Snapshot::Directory->new( root => Fixture::checkout( 'prereqs.yml' => $WRITTEN ) ) ) ],
        [ 'fail', 'templates/prereqs.yml needs the variables PERL_FLOOR in .conformance.yml' ], 'fails, and names the variable'
    );
};

subtest update => sub {
    my $root   = Fixture::checkout();
    my $update = Fixture::run_update( file_template(), $root );
    is( $update->changes,                                       [ { action => 'create', path => 'prereqs.yml' } ], 'a missing file is created' );
    is( $root->child('prereqs.yml')->slurp,                     $WRITTEN,                                          'from the template, with the variables filled in' );
    is( Fixture::run_update( file_template(), $root )->changes, [],                                                'and a second update has nothing to do' );

    $root   = Fixture::checkout( 'prereqs.yml' => "the text of the repository\n" );
    $update = Fixture::run_update( file_template(), $root );
    is( $update->changes,                   [],                             'a file that differs is not replaced' );
    is( $root->child('prereqs.yml')->slurp, "the text of the repository\n", 'so what it says is kept' );
    is(
        $update->manual, ['prereqs.yml differs from templates/prereqs.yml: move what it says that the template lacks to where it belongs, then replace it with the template'],
        'and a person is told what to do with it'
    );

    $update = Fixture::run_update( file_template( replace => 1 ), $root );
    is( $update->changes,                   [ { action => 'replace', path => 'prereqs.yml' } ], 'with replace, a file that differs is replaced' );
    is( $root->child('prereqs.yml')->slurp, $WRITTEN,                                           'by the template' );
};

subtest 'update: a dry run' => sub {
    my $root   = Fixture::checkout();
    my $before = Fixture::tree_of($root);
    my $update = Fixture::run_update( file_template(), $root, 1 );
    is( $update->changes,        [ { action => 'create', path => 'prereqs.yml' } ], 'says what it would write' );
    is( Fixture::tree_of($root), $before,                                           'and changes nothing on disk' );
};

done_testing;
