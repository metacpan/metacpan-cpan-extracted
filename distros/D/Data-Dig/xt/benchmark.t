use strict;
use warnings;

# How long dig and dig_m take to walk three methods, against the guarded chain
# they replace (#74). All three are timed in the same run, so the ratio holds
# on any machine. prove -v shows the Benchmark table.

use Test::More tests => 1;

use Benchmark qw(cmpthese timethese);
use English qw(-no_match_vars);
use FindBin ();

# The walk in Data::Dig, even where Data::Dig::XS is installed
BEGIN { $ENV{PERL_DATA_DIG_BACKEND} = 'PP' }    ## no critic (RequireLocalizedPunctuationVars) for this process

use Data::Dig qw(dig dig_m);

use lib "$FindBin::Bin/../t/lib";
use Local::Fixture::Record;

# As v5.44.0; before 5.10, $^V interpolates as characters, not digits
my $perl_version = sprintf 'v%vd', $PERL_VERSION;

# CPU seconds to run each walk for
my $cpu_seconds = 1;

# Each function's time per call, as a multiple of the guarded chain's, on the
# latest stable Perl, which CI runs xt on. A change that moves it fails, in
# either direction: update it when that was the change's aim.
my @functions = (
    { function_name => 'dig',   function => \&dig,   expected_times_as_long => 3.9 },
    { function_name => 'dig_m', function => \&dig_m, expected_times_as_long => 4.1 },
);

# For differences between machines; runs on one machine differ by about 2%
my $tolerance = 0.25;

my $order = Local::Fixture::Record->new(
    customer => Local::Fixture::Record->new( address => Local::Fixture::Record->new( city => 'Oakland' ) ) );

subtest 'dig(...) and dig_m(...) take as long as expected, against the guarded chain' => sub {
    plan tests => 2 * @functions;

    my %walk_named = (
        guarded => sub {
            my $city = $order && $order->customer && $order->customer->address && $order->customer->address->city;
        },
        dig   => sub { my $city = dig( $order, qw(customer address city) ) },
        dig_m => sub { my $city = dig_m( $order, qw(customer address city) ) },
    );

    my $results_named = timethese( -$cpu_seconds, \%walk_named, 'none' );

    note "Perl $perl_version";
    note join "\n", map { sprintf '%-8s %12s %8s %8s %8s', @$_ } @{ cmpthese( $results_named, 'none' ) };

    my $guarded_seconds_per_call = seconds_per_call( $results_named->{guarded} );

    for my $function_entry (@functions) {
        my $function_name          = $function_entry->{function_name};
        my $function               = $function_entry->{function};
        my $expected_times_as_long = $function_entry->{expected_times_as_long};

        # A walk that went wrong could be fast for that reason alone
        is( scalar $function->( $order, qw(customer address city) ), 'Oakland', "$function_name(...) walks the chain" );

    SKIP: {
            # Blead's speed moves between commits; the table still shows it
            skip "$function_name(...)'s speed isn't checked on a development Perl, $perl_version", 1 if is_development_perl();

            my $times_as_long = seconds_per_call( $results_named->{$function_name} ) / $guarded_seconds_per_call;
            my $lowest        = $expected_times_as_long * ( 1 - $tolerance );
            my $highest       = $expected_times_as_long * ( 1 + $tolerance );

            my $percent_tolerance = 100 * $tolerance;

            ok( $times_as_long >= $lowest && $times_as_long <= $highest,
                "$function_name(...) takes $expected_times_as_long times as long as the guarded chain, give or take $percent_tolerance%"
              )
                or diag sprintf( 'It took %.1f times as long, on Perl %s.', $times_as_long, $perl_version ),
                "\nIf the change was meant to make it faster or slower, update expected_times_as_long.";
        }
    }
};

sub seconds_per_call {
    my ($result) = @_;

    my $seconds_per_call = $result->cpu_p / $result->iters;

    return $seconds_per_call;
}

# Perl's development releases, and blead, have an odd minor version
sub is_development_perl {
    my ($minor_version) = $perl_version =~ /\A v \d+ [.] (\d+) /x;

    my $is_development_perl = $minor_version % 2;

    return $is_development_perl;
}
