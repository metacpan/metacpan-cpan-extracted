package Test2::Tools::FastCheck::Arbitrary::Constant;

use v5.36;

# Ported from src/arbitrary/_internals/ConstantArbitrary.ts,
# src/arbitrary/{constant,constantFrom,falsy,boolean,mapToConstant,context}.ts and
# src/arbitrary/_internals/mappers/{IndexToMappedConstant,IndexToCodePointRanges}.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer nat);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(no_bias);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_boolean same_value value_key);
use Test2::Tools::FastCheck::Value qw(clone_value has_clone_method);

our @EXPORT_OK = qw(
    constant constant_from falsy boolean map_to_constant context
    index_to_mapped_constant_mapper_for
);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

sub new ($class, @values) { bless { values => \@values }, $class }

sub generate ($self, $mrng, $bias_factor) {
    my $values = $self->{values};
    my $index  = @$values == 1 ? 0 : $mrng->next_int(0, $#$values);
    my $value  = $values->[$index];
    return Value->new($value, $index, sub { clone_value($value) }) if has_clone_method($value);

    return Value->new($value, $index);
}

sub can_shrink_without_context ($self, $value) {
    my $values = $self->{values};
    return same_value($values->[0], $value) if @$values == 1;
    my $lookup = $self->{lookup} //= { map { value_key($_) => 1 } @$values };
    return exists $lookup->{ value_key($value) };
}

sub shrink ($self, $value, $context) {
    return Stream->nil
        if defined $context && $context == 0 || same_value($value, $self->{values}[0]);
    return Stream->of(Value->new($self->{values}[0], 0));
}

sub constant ($value) { __PACKAGE__->new($value) }

sub constant_from (@values) {
    fail('fc->constant_from expects at least one parameter') unless @values;
    return __PACKAGE__->new(@values);
}

# The values considered as false differ from the ones of JavaScript
sub falsy () { constant_from(!!0, undef, 0, '0', '') }

sub boolean () {
    return no_bias(
        integer(min => 0, max => 1)->map(
            sub ($v) { $v == 1 },
            sub ($v) {
                assert_unmappable(is_boolean($v));
                $v ? 1 : 0;
            },
        )
    );
}

# Entries: { num => how many values, build => sub ($index_in_entry) { ... } }
sub index_to_mapped_constant_mapper_for (@entries) {
    my @from;
    my $current_from = 0;

    for my $entry (@entries) {
        push @from, $current_from;
        $current_from += $entry->{num};
    }

    return sub ($choice_index) {
        my ($min, $max) = (0, scalar @from);

        while ($max - $min > 1) {
            my $mid = ($min + $max) >> 1;

            if ($choice_index < $from[$mid]) {
                $max = $mid;
            } else {
                $min = $mid;
            }
        }

        return $entries[$min]{build}->($choice_index - $from[$min]);
    };
}

sub _index_to_mapped_constant_unmapper_for (@entries) {
    my $reverse_mapping;
    return sub ($value) {
        if (!$reverse_mapping) {
            my $choice_index = 0;

            for my $entry (@entries) {
                $reverse_mapping->{ value_key($entry->{build}->($_)) } = $choice_index++
                    for 0 .. $entry->{num} - 1;
            }
        }

        my $choice_index = $reverse_mapping->{ value_key($value) };
        assert_unmappable(defined $choice_index);

        return $choice_index;
    };
}

sub map_to_constant (@entries) {
    fail('fc->map_to_constant expects at least one option') unless @entries;

    my $num_choices = 0;

    for my $entry (@entries) {
        fail(
            'fc->map_to_constant expects all options to have a number of entries greater or equal to zero'
        ) if $entry->{num} < 0;

        $num_choices += $entry->{num};
    }

    fail('fc->map_to_constant expects at least one choice among options') if $num_choices == 0;

    return nat($num_choices - 1)
        ->map(
            index_to_mapped_constant_mapper_for(@entries),
            _index_to_mapped_constant_unmapper_for(@entries)
        );
}

sub context () { constant(Test2::Tools::FastCheck::Context->new) }

# Logs attached to a run, printed as part of the counterexample
package Test2::Tools::FastCheck::Context;

use Test2::Tools::FastCheck::Stringify ();
use overload '""' => sub ($self, @) { $self->FC_TO_STRING }, 'bool' => sub { 1 }, fallback => 1;

sub new ($class) { bless { logs => [] }, $class }

sub log ($self, $data) {
    push @{ $self->{logs} }, "$data";
    return;
}

sub logs ($self) { @{ $self->{logs} } }

sub size ($self) { scalar @{ $self->{logs} } }

sub FC_CLONE ($self) { (ref $self)->new }

sub FC_TO_STRING ($self) {
    Test2::Tools::FastCheck::Stringify::stringify({ logs => $self->{logs} });
}

1;
