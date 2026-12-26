package Test2::Tools::FastCheck::Arbitrary::Recursive;

use v5.36;

# Ported from src/arbitrary/{letrec,memo,chainUntil}.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::Wrappers;
use Test2::Tools::FastCheck::Util qw(fail);

our @EXPORT_OK = qw(letrec memo chain_until);

# The arbitraries reference each others: they are never released by perl. That's
# why letrec should be called once, not within a run.
sub letrec ($builder) {
    my %pool;
    my $tie  = sub ($name) { $pool{$name} //= Test2::Tools::FastCheck::Arbitrary::Lazy->new($name) };
    my $arbs = $builder->($tie);
    fail('fc->letrec expects its builder to return a hash reference') unless ref $arbs eq 'HASH';

    $tie->($_)->{underlying} = $arbs->{$_} for keys %$arbs;
    return $arbs;
}

my $context_remaining_depth = 10;

sub memo ($builder) {
    my %previous;
    return sub ($max_depth = undef) {
        my $n = $max_depth // $context_remaining_depth;

        return $previous{$n} //= do {
            my $previous_depth = $context_remaining_depth;
            $context_remaining_depth = $n - 1;

            my $arb = $builder->($n);
            $context_remaining_depth = $previous_depth;
            $arb;
        };
    };
}

sub chain_until ($start_arb, $chainer) {
    return Test2::Tools::FastCheck::Arbitrary::ChainUntil->new($start_arb, $chainer);
}

package Test2::Tools::FastCheck::Arbitrary::ChainUntil;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

use constant Value => 'Test2::Tools::FastCheck::Value';

sub new ($class, $start_arb, $chainer) {
    bless { start_arb => $start_arb, chainer => $chainer }, $class;
}

sub _entry ($arb, $value, $cloned_mrng) {
    return {
        arbitrary   => $arb,
        value       => $value->value_,
        context     => $value->context,
        cloned_mrng => $cloned_mrng
    };
}

# Appends the entries following the last one
sub _complete ($self, $entries, $mrng, $bias_factor) {
    # $_[0] is an alias, hence the variable: the history has to stay as it is
    while (defined(my $next_arb = $self->{chainer}->(my $argument = $entries->[-1]{value}))) {
        my $cloned_mrng = $mrng->clone;
        push @$entries, _entry($next_arb, $next_arb->generate($mrng, $bias_factor), $cloned_mrng);
    }

    return;
}

sub generate ($self, $mrng, $bias_factor) {
    my $cloned_mrng = $mrng->clone;
    my $arb         = $self->{start_arb};
    my @entries     = (_entry($arb, $arb->generate($mrng, $bias_factor), $cloned_mrng));

    $self->_complete(\@entries, $mrng, $bias_factor);
    return Value->new(
        $entries[-1]{value},
        { bias_factor => $bias_factor, chain_entries => \@entries, current_shrink_level => 0 }
    );
}

sub can_shrink_without_context ($self, $value) { !!0 }

sub shrink ($self, $value, $context) {
    my $Stream = 'Test2::Tools::FastCheck::Stream';
    return $Stream->nil unless ref $context eq 'HASH' && exists $context->{chain_entries};

    my ($entries, $first_level, $bias_factor) =
        @$context{ qw(chain_entries current_shrink_level bias_factor) };

    return $Stream->join_all(
        map {
            my $level = $_;
            my $entry = $entries->[$level];

            $Stream->lazy(sub {
                $entry->{arbitrary}->shrink($entry->{value}, $entry->{context})
                    ->map(sub ($shrunk) {
                        my @new_entries = (
                            @$entries[ 0 .. $level - 1 ],
                            _entry($entry->{arbitrary}, $shrunk, $entry->{cloned_mrng})
                        );

                        $self->_complete(\@new_entries, $entry->{cloned_mrng}->clone, $bias_factor);

                        return Value->new(
                            $new_entries[-1]{value},
                            {
                                bias_factor          => $bias_factor,
                                chain_entries        => \@new_entries,
                                current_shrink_level => $level
                            }
                        );
                    });
            });
        } $first_level .. $#$entries
    );
}

1;
