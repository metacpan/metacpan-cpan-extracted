package Infisical::SDK::Error::Validation;

use Moo;

extends 'Infisical::SDK::Error';

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Error::Validation - A method was called with invalid arguments

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);

    # secret_name is missing, so nothing is sent to Infisical.
    eval { $infisical->secrets->get( project_id => $project_id, environment => 'dev' ) };
    if ( blessed $@ && $@->isa('Infisical::SDK::Error::Validation') ) {
        die "Fix the call: $@";
    }

=head1 DESCRIPTION

Thrown when a method is called with a missing, unknown or invalid argument.
Nothing was sent to the server. The message names the method and the
argument:

    Infisical::SDK::Secrets->get: missing required parameter: project_id at app.pl line 12.

See L<Infisical::SDK::Error> for the attributes every exception has.

=cut
