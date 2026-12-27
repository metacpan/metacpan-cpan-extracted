package Praxo::Contract04::JsonParseError;

use strict;
use warnings;
use overload '""' => sub { $_[0]->{message} }, fallback => 1;

our $VERSION = '0.21.0';

sub new {
    my ($class, $code, $message) = @_;
    return bless { code => $code, message => $message }, $class;
}

sub code { return $_[0]->{code} }
sub message { return $_[0]->{message} }

1;

=head1 NAME

Praxo::Contract04::JsonParseError - Strict JSON parse failure with diagnostic code

=cut
