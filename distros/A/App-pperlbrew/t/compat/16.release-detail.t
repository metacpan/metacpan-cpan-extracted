#!perl
use Test2::V0;
use App::pperlbrew;
use File::Temp qw( tempdir );
$App::pperlbrew::PPERLBREW_ROOT = tempdir( CLEANUP => 1 );
$App::pperlbrew::PPERLBREW_HOME = tempdir( CLEANUP => 1 );
$ENV{PPERLBREW_ROOT} = $App::pperlbrew::PPERLBREW_ROOT;

subtest 'parse "perl-5.18.2"' => sub {
    my $app = App::pperlbrew->new();

    my $rd = $app->release_detail("perl-5.18.2");

    ok defined( $rd->{type} );
    ok defined( $rd->{version} );
    ok defined( $rd->{tarball_url} );
    ok defined( $rd->{tarball_name} );

    is $rd->{type}, "perl";
    is $rd->{version}, "5.18.2";
};

subtest 'parse "5.18.2"' => sub {
    my $app = App::pperlbrew->new();

    my $rd = $app->release_detail("5.18.2");

    ok defined( $rd->{type} );
    ok defined( $rd->{version} );
    ok defined( $rd->{tarball_url} );
    ok defined( $rd->{tarball_name} );

    is $rd->{type}, "perl";
    is $rd->{version}, "5.18.2";
};

done_testing;
