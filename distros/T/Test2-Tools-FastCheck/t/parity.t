use v5.36;
use lib 't/lib';
use Test2::V0;

# Compares with the fixtures recorded from fast-check by author/parity: for the
# same seed, both have to generate the same values and to shrink them alike.

use JSON::PP ();
use List::Util qw(max);
use ParityCanon;
use ParityCases;
use ParityScenarios;
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Arbitrary::String ();

# The strings favoured by the port are not the ones favoured by fast-check
Test2::Tools::FastCheck::Arbitrary::String::set_dangerous_strings(qw(
    __defineGetter__ __defineSetter__ __lookupGetter__ __lookupSetter__ __proto__ constructor
    hasOwnProperty isPrototypeOf propertyIsEnumerable toLocaleString toString valueOf
    apply arguments bind call caller length name prototype key ref
));

my @SEEDS     = (42, -1705, 2147483647);
my $MAX_CALLS = 400;
my %only      = map { $_ => 1 } split /,/, $ENV{PARITY_ONLY} // '';

sub read_fixture ($name) {
    open my $fh, '<:raw', "t/parity/$name.json" or die "$name: $!";
    return JSON::PP->new->decode(do {
        local $/;
        <$fh>;
    });
}

sub shrink_with ($arb, $view, $ignore_repeated, $is_ok, %params) {
    my $last;
    my $num_calls = 0;

    my $details = fc->check(
        fc->property(
            $arb,
            sub ($value) {
                die Test2::Tools::FastCheck::Precondition->new(1) if ++$num_calls > $MAX_CALLS;

                my $text = canon($view->($value));
                return 1
                    if $is_ok->($text) || $ignore_repeated && defined $last && $text eq $last;

                $last = $text;
                return 0;
            }
        ),
        %params
    );

    return [
        @$details{ qw(num_runs num_shrinks counterexample_path) },
        defined $last ? shorten($last) : undef
    ];
}

sub is_ok_by_hash ($text) { fc->hash($text) % 3 != 0 }

subtest arbitraries => sub {
    my $expected = read_fixture('arbitraries');
    my @cases    = parity_cases();
    my %seen;

    while (my ($name, $case) = splice @cases, 0, 2) {
        $seen{$name} = 1;
        next if %only && !$only{$name};

        my ($builder, $view) = ref $case eq 'ARRAY' ? @$case : ($case, sub ($v) { $v });
        my $arb     = $builder->();
        my $fixture = $expected->{$name} // die "Missing fixture for $name";
        my @target  = ($arb, $view, $fixture->{ignore_repeated});

        subtest $name => sub {
            for my $seed (@SEEDS) {
                my (@texts, @values);
                fc->check(
                    fc->property(
                        $arb,
                        sub ($value) {
                            push @texts, canon($view->($value));
                            push @values, $value;
                            return;
                        }
                    ),
                    seed     => $seed,
                    num_runs => 30
                );

                is [ map { shorten($_) } @texts ], $fixture->{samples}{$seed},
                   "samples - seed $seed";
                is shrink_with(@target, \&is_ok_by_hash, seed => $seed),
                   $fixture->{by_hash}{$seed}, "shrink by hash - seed $seed";

                my $limit = int(max(map { length } @texts) / 2);

                is [
                    $limit,
                    @{
                        shrink_with(
                            @target,
                            sub ($text) { length $text < $limit },
                            seed => $seed
                        )
                    }
                ],
                   $fixture->{by_length}{$seed}, "shrink by length - seed $seed";

                next if $seed != $SEEDS[0];

                for my $from_example (@{ $fixture->{from_example} }) {
                    my ($index, @outcome) = @$from_example;
                    my $is_first = 1;
                    my $is_ok    =
                            sub ($text) { $is_first ? ($is_first = 0) : is_ok_by_hash($text) };

                    is shrink_with(
                        @target,
                        $is_ok,
                        seed     => $seed,
                        examples => [ [ $values[$index] ] ]
                    ),
                       \@outcome,
                       "shrink without context - sample $index";
                }
            }
        };
    }

    is [ sort keys %seen ], [ sort keys %$expected ], 'no case has been forgotten';
};

subtest scenarios => sub {
    my $expected  = read_fixture('scenarios');
    my %scenarios = parity_scenarios();

    is [ sort keys %scenarios ], [ sort keys %$expected ], 'no scenario has been forgotten';

    for my $name (sort keys %scenarios) {
        next if %only && !$only{$name};
        is $scenarios{$name}->(), $expected->{$name}, $name;
    }
};

done_testing;
