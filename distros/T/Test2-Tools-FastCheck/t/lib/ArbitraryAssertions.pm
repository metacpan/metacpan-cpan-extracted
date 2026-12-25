package ArbitraryAssertions;

use v5.36;

# Generic expectations on arbitraries. Counterpart of
# src/arbitrary/__test-helpers__/ArbitraryAssertions.ts in fast-check.

use Exporter 'import';
use ParityCanon;
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Property qw(run_id_to_frequency);
use Test2::Tools::FastCheck::Random;
use Test2::Tools::FastCheck::Random::XorShift128Plus;

our @EXPORT = qw(assert_arbitrary mrng_for);

sub mrng_for ($seed) {
    return Test2::Tools::FastCheck::Random->new(
        Test2::Tools::FastCheck::Random::XorShift128Plus->new($seed)
    );
}

# assert_arbitrary($builder, $is_correct, %options)
#   constraints:       arbitrary producing what is passed to $builder and as second argument to $is_correct
#   without_context:   values can be shrunk without any context
#   num_runs
sub assert_arbitrary ($builder, $is_correct, %options) {
    my @parameters = (
        $options{constraints} // fc->constant(undef),
        fc->integer,
        fc->nat(200),
        fc->boolean,
        fc->iterator(fc->nat, min_length => 9 ** 9 ** 9),
    );

    fc->assert(
        fc->property(
            @parameters,
            sub ($constraints, $seed, $run_id, $is_biased, $choices) {
                my $arb         = $builder->($constraints);
                my $bias_factor = $is_biased ? run_id_to_frequency($run_id) : undef;
                my $value       = $arb->generate(mrng_for($seed), $bias_factor);
                my $check       = sub ($v, $step) {
                    return if $is_correct->($v->value_, $constraints);
                    die "$step: incorrect value " . canon($v->value_) . "\n";
                };

                $check->($value, 'generate');
                my $again = $arb->generate(mrng_for($seed), $bias_factor);
                die "generate: not reproducible\n"
                    if canon($again->value_) ne canon($value->value_);

                my $walk = sub ($name, $current, $context) {
                    for my $depth (1 .. 30) {
                        my @candidates = $arb->shrink($current, $context)->take(8)->to_list
                            or return;
                        $check->($_, $name) for @candidates;
                        my $picked = $candidates[ $choices->next % @candidates ];
                        ($current, $context) = ($picked->value_, $picked->context);
                    }
                };

                $walk->('shrink', $value->value_, $value->context);

                if ($options{without_context}) {
                    die "can_shrink_without_context: rejected its own value\n"
                        unless $arb->can_shrink_without_context($value->value_);
                    $walk->('shrink without context', $value->value_, undef);
                }

                return;
            }
        ),
        num_runs => $options{num_runs} // 40
    );
}

1;
