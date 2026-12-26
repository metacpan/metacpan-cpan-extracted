package Test2::Tools::FastCheck::Value;

use v5.36;

# Ported from src/check/arbitrary/definition/Value.ts and src/check/symbols.ts

use Exporter 'import';
use Hash::Util::FieldHash qw(fieldhash);
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(has_clone_method clone_if_needed clone_value set_clone_method);

# A stateful value can tell how to get a fresh copy of itself:
# - objects implement a method called FC_CLONE,
# - for references that cannot have methods, the cloner gets recorded here.
fieldhash my %cloner_of;

sub set_clone_method ($ref, $cloner) {
    $cloner_of{$ref} = $cloner;
    return $ref;
}

sub has_clone_method ($v) {
    return !!0 unless ref $v;
    return !!1 if %cloner_of && exists $cloner_of{$v};
    return !!(blessed($v) && $v->can('FC_CLONE'));
}

sub clone_value ($v) {
    return scalar $cloner_of{$v}->() if exists $cloner_of{$v};
    return scalar $v->FC_CLONE;
}

sub clone_if_needed ($v) { ref $v && has_clone_method($v) ? clone_value($v) : $v }

sub new ($class, $value, $context = undef, $custom_get_value = undef) {
    return bless {
        value_           => $value,
        context          => $context,
        has_to_be_cloned => defined $custom_get_value
            || (ref $value && has_clone_method($value)),
        read_once        => !!0,
        custom_get_value => $custom_get_value,
    }, $class;
}

sub context ($self) { $self->{context} }

sub has_to_be_cloned ($self) { $self->{has_to_be_cloned} }

# The raw value, never cloned
sub value_ ($self) { $self->{value_} }

# The value itself for the first read, a clone of it for the next ones
sub value ($self) {
    return $self->{value_} unless $self->{has_to_be_cloned};
    return $self->{custom_get_value}->() if $self->{custom_get_value};

    if (!$self->{read_once}) {
        $self->{read_once} = !!1;
        return $self->{value_};
    }

    return clone_value($self->{value_});
}

1;
