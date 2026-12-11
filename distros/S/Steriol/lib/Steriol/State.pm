package Steriol::State;

use v5.36;
use strict;
use warnings;
use Carp ();

our $VERSION = '0.002';

sub new ($class, %arg) {
    my $name = delete $arg{name};
    Carp::croak('Steriol::State: the state name is a non-empty string')
        unless defined $name && !ref $name && length $name;
    my $origin = delete $arg{origin};
    if (defined $origin) {
        Carp::croak('Steriol::State: origin is undef or [$file, $line, $column]')
            unless ref $origin eq 'ARRAY' && @$origin == 3
            && defined $origin->[0] && !ref $origin->[0]
            && ($origin->[1] // '') =~ /\A[0-9]+\z/ && ($origin->[2] // '') =~ /\A[0-9]+\z/;
        $origin = [@$origin];
    }
    my $message_id = delete $arg{message_id};
    Carp::croak('Steriol::State: message_id is undef or a string')
        if defined $message_id && ref $message_id;
    my $data = delete $arg{data};
    Carp::croak('Steriol::State: unknown argument ' . join(', ', sort keys %arg)) if %arg;
    return bless { name => $name, origin => $origin, message_id => $message_id, data => $data }, $class;
}

sub name       ($self) { $self->{name} }
sub origin     ($self) { $self->{origin} }
sub message_id ($self) { $self->{message_id} }
sub data       ($self) { $self->{data} }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::State - a rud1 state with its origin, the value of C<rud1.state>

=head1 SYNOPSIS

    use Steriol::State;

    my $s = Steriol::State->new(
        name       => 'error',
        origin     => ['main.rud', 12, 5],
        message_id => 'div_zero',
        data       => { dividend => 1 },
    );

=head1 DESCRIPTION

In rud1 a computation that cannot give a value gives a state instead
(C<error>, C<underflow>, ...), which remembers where it arose. A
C<Steriol::State> carries such a state: its name, its origin (file, line,
column) or undef, a message id or undef, and one data value.

=head1 METHODS

=head2 new

    Steriol::State->new(name => $name, origin => [$file, $line, $col],
                        message_id => $id, data => $value)

Only C<name> is required.

=head2 name

The state name.

=head2 origin

An array ref C<[$file, $line, $column]>, or undef.

=head2 message_id

The message id, a string, or undef.

=head2 data

The data, any value.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">, L<rud1|https://rud1-lang.org>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
