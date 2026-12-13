#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Find ();

# The distribution is C, and XS that shows it. What is Perl is the terminal: nothing
# else has a sub in it.

plan skip_all => 'run from the distribution' unless -d 'include/rt';

my (%terminal, %other);
File::Find::find({ no_chdir => 1, wanted => sub {
    return unless m/\.pm\z/;
    open my $fh, '<', $_ or die "cannot read $_: $!";
    my $subs = 0;
    while (my $line = <$fh>) {
        last if $line =~ m/^__END__/;
        $subs++ if $line =~ m/^\s*sub\s+\w/ || $line =~ m/^use constant/;
    }
    (m{/CLI(?:\.pm|/(?:Craft|Panel|Scene)\.pm)\z} ? \%terminal : \%other)->{$_} = $subs;
} }, 'lib');

is(scalar keys %terminal, 4, 'the terminal is four modules');
is_deeply({ map { $_ => $other{$_} } grep { $other{$_} } keys %other }, {}, 'and no other has any Perl in it');
cmp_ok(scalar keys %other, '>=', 9, 'of all the rest');

require Rocket::Touchdown;
for my $has (qw/Fixed::mul Fixed::text Flight::new Flight::input Record::parse Record::link Session::advance
                Solver::warm Vehicle::hold View::gauges View::says CLI::Raster::changes/) {
    no strict 'refs';
    require B;
    my $code = \&{"Rocket::Touchdown::$has"};
    ok(B::svref_2object($code)->XSUB, "$has is C");
}

done_testing;
