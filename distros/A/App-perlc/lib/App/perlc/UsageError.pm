package App::perlc::UsageError;

use strict;
use warnings;

use overload
    '""'     => sub { $_[0]->message },
    fallback => 1;

sub throw {
    my ( $class, $message ) = @_;

    die bless { message => $message }, $class;
}

sub caught {
    my ( $class, $error ) = @_;

    my $usage_error
        = ref $error eq $class
        ? $error
        : undef;

    return $usage_error;
}

sub message {
    my $self = shift;

    return $self->{message};
}

1;

__END__

=head1 NAME

App::perlc::UsageError - A mistake the user can fix, such as a bad plugin configuration

=head1 SYNOPSIS

    sub build_add_config {
        my ( $self, $assignment ) = @_;

        if ( $assignment !~ /\A\w+=/ ) {
            $self->throw_usage_error("My::Plugin::SetEnv: '$assignment' is not NAME=value");
        }

        return $self->SUPER::build_add_config($assignment);
    }

=head1 DESCRIPTION

perlc prints a usage error's message, points to --help and exits.  It rethrows anything else as a bug.

A plugin throws one for a bad configuration with throw_usage_error, from L<App::perlc::Plugin>, which loads this class only when it throws.  The message is bare, with no final newline or period.  The error stringifies to its message.

=head1 METHODS

=over 4

=item throw( $message )

Dies with a new App::perlc::UsageError holding $message.

=item caught( $error )

Returns $error if it is an App::perlc::UsageError, or undef.

=item message

Returns the message.

=back

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
