use strict;
use warnings;

# Random walks do the same with Data::Dig::XS as with Data::Dig's own walk: the
# same results, errors, context and $@, and the same methods run in the same
# order. Local::RandomWalk makes them up, and says what is left out.
#
# A process has one of the two, chosen as Data::Dig loads, so each takes the
# walks in a perl of its own, from the same seed. A failure prints the seed. To
# take its walks again, with the same Perl:
#
#     prove -b xt/random-walks.t :: SEED

use Test::More tests => 3;

use FindBin ();

my $walk_count = 10_000;
my $most_shown = 3;

my ($seed) = @ARGV;
if ( !defined $seed ) {
    $seed = int rand 2**31;
}
die "The seed is '$seed', not a whole number\n" if $seed !~ /\A[0-9]+\z/;

my $to_repeat = "To repeat: prove -b $0 :: $seed";
note $to_repeat;

my @pp_lines = lines_from_walks('PP');
my @xs_lines = lines_from_walks('XS');

# The first line is the backend; then a walk is two lines, its source and what
# it did
my @different;
for my $walk_number ( 1 .. $walk_count ) {
    my ( $source_line, $outcome_line ) = ( 2 * $walk_number - 1, 2 * $walk_number );

    last if $outcome_line > $#pp_lines || $outcome_line > $#xs_lines;

    if ( "@pp_lines[ $source_line, $outcome_line ]" ne "@xs_lines[ $source_line, $outcome_line ]" ) {
        push @different,
            "Walk $walk_number: $pp_lines[$source_line]\nPP: $pp_lines[$outcome_line]\nXS: $xs_lines[$outcome_line]\n";
    }
}

ok( !@different, 'every walk does the same with either' ) or do {
    my $last_shown = @different > $most_shown ? $most_shown - 1 : $#different;
    diag scalar @different, " walks differ. The first:\n", join( "\n", @different[ 0 .. $last_shown ] ), "\n$to_repeat";
};

# The lines Local::RandomWalk prints, from a perl with that backend. Passes if
# it was the backend, and took every walk
sub lines_from_walks {
    my ($backend) = @_;

    my @include_options = map {"-I$_"} "$FindBin::Bin/../t/lib", grep { !ref } @INC;
    my $command         = join ' ', map {qq{"$_"}} $^X, @include_options, '-MLocal::RandomWalk', '-e',
        "Local::RandomWalk->print_walks( $seed, $walk_count )";

    # The order of a hash's keys is the order its values are destroyed in
    local $ENV{PERL_DATA_DIG_BACKEND} = $backend;
    local $ENV{PERL_HASH_SEED}        = 0;
    local $ENV{PERL_PERTURB_KEYS}     = 0;

    my @lines  = qx{$command};    ## no critic (ProhibitBacktickOperators) core only
    my $status = $?;
    chomp @lines;

    my $is_complete = $status == 0 && @lines == 1 + 2 * $walk_count && $lines[0] eq $backend;

    ok( $is_complete, "$backend took $walk_count walks" )
        or diag "It exited with wait status $status. The last lines it printed:\n",
        join( "\n", @lines > 2 ? @lines[ -2, -1 ] : @lines ), "\n$to_repeat";

    return @lines;
}
