package Test2::Tools::FastCheck::Callable;

use v5.36;

# A code reference with extra behaviours: it can be cloned, printed and may have
# methods. Replaces the functions extended with extra properties of fast-check.

use Hash::Util::FieldHash qw(fieldhash);
use overload '""' => sub ($self, @) { $self->FC_TO_STRING }, 'bool' => sub { 1 }, fallback => 1;

fieldhash my %behaviours_of;

# %behaviours: clone => sub { ... }, to_string => sub { ... }
sub new ($class, $code, %behaviours) {
    my $self = bless $code, $class;
    $behaviours_of{$self} = \%behaviours;
    return $self;
}

sub FC_CLONE ($self) { $behaviours_of{$self}{clone}->() }

sub FC_TO_STRING ($self) { $behaviours_of{$self}{to_string}->() }

sub _behaviour ($self, $name) { $behaviours_of{$self}{$name} }

# Function received by the properties based on fc->gen
package Test2::Tools::FastCheck::Callable::Gen;

our @ISA = ('Test2::Tools::FastCheck::Callable');

sub values ($self) { $self->_behaviour('values')->() }

# Lazy list of values produced by fc->iterator
package Test2::Tools::FastCheck::Callable::Iterator;

our @ISA = ('Test2::Tools::FastCheck::Callable');

sub next ($self) { $self->() }

sub take ($self, $count) {
    my @values;

    while ($count-- > 0) {
        my @next = $self->() or last;
        push @values, @next;
    }

    return @values;
}

1;
