package Praxo::Errors;

use strict;
use warnings;
use Exporter 'import';
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(praxo_error error_code);

sub praxo_error {
    my ($code, $message) = @_;
    die bless { code => $code, message => $message }, 'Praxo::Errors::Error';
}

sub error_code {
    my ($error) = @_;
    return '' unless blessed($error) && $error->isa('Praxo::Errors::Error');
    return $error->{code} // '';
}

package Praxo::Errors::Error;

use overload '""' => sub { $_[0]->{message} }, fallback => 1;

1;
