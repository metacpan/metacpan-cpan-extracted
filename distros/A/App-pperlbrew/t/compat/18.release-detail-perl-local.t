#!perl
use Test2::V0;

use App::pperlbrew;
use File::Temp qw( tempdir );
$App::pperlbrew::PPERLBREW_ROOT = tempdir( CLEANUP => 1 );
$App::pperlbrew::PPERLBREW_HOME = tempdir( CLEANUP => 1 );
$ENV{PPERLBREW_ROOT} = $App::pperlbrew::PPERLBREW_ROOT;

my $app = App::pperlbrew->new();
$app->cpan_mirror("https://www.cpan.org");

my $rd = { type => "perl", "version" => "5.18.2" };
my ($error, undef) = $app->release_detail_perl_local("perl-5.18.2", $rd);

ok !$error, 'no error';
ok defined( $rd->{tarball_url} ), 'tarball_url is defined';
ok defined( $rd->{tarball_name} ), 'tarball_name is defined';

is $rd->{tarball_url}, "https://www.cpan.org/authors/id/R/RJ/RJBS/perl-5.18.2.tar.bz2",
    'tarball_url is correct';
is $rd->{tarball_name}, "perl-5.18.2.tar.bz2",
    'tarball_name is correct';

done_testing;
