package Math::RiceMath::Sequences::Error::InvalidInput;

use strict;
use warnings;

use parent -norequire, 'Math::RiceMath::Sequences::Error';

our $VERSION = 'v0.1.1';

sub message {
    my ($self) = @_;
    return "invalid input $self->{name}: $self->{reason}";
}

1;

__END__

=head1 NAME

Math::RiceMath::Sequences::Error::InvalidInput - the invalid input error

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::Error ();
    my $error = Math::RiceMath::Sequences::Error::InvalidInput->new(name => 'n', reason => 'outside domain');
    print $error->message, "\n";

=head1 DESCRIPTION

A subclass of C<Math::RiceMath::Sequences::Error> with the fields C<name>
and C<reason>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
