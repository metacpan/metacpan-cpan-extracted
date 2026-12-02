package Infisical::SDK::Args;

use strict;
use warnings;

use Exporter     qw(import);
use Scalar::Util qw(blessed);
use Type::Params qw(compile_named);

use Infisical::SDK::Error;

our @EXPORT_OK = qw(named_args);

sub named_args {
    my ( $method, @spec ) = @_;
    my $compiled = compile_named(@spec);
    my @required = _required_names(@spec);

    return sub {
        my @args = @_;

        my $named = @args == 1 && ref $args[0] eq 'HASH' ? $args[0] : @args % 2 ? undef : {@args};
        Infisical::SDK::Error::Validation->throw("$method: expected named arguments (key => value pairs)")
            unless $named;

        # Type::Params reports a missing argument only as a wrong argument count, so name it here.
        if ( my @missing = grep { !exists $named->{$_} } @required ) {
            Infisical::SDK::Error::Validation->throw( "$method: missing required argument: " . join q{, }, @missing );
        }

        my $result = eval { $compiled->(@args) };
        return _stringify($result) if $result;

        Infisical::SDK::Error::Validation->throw( "$method: " . _describe($@) );
    };
}

# JSON::MaybeXS encodes a scalar last used as a number as a JSON number, and
# Infisical rejects a number where it expects a string, so plain values are
# copied as strings. Objects, such as a ua, are left alone.
sub _stringify {
    my ($value) = @_;
    return [ map { _stringify($_) } @{$value} ]                        if ref $value eq 'ARRAY';
    return { map { $_ => _stringify( $value->{$_} ) } keys %{$value} } if ref $value eq 'HASH';
    return defined $value && !ref $value ? "$value" : $value;
}

sub _required_names {
    my @spec = @_;
    my @required;
    while ( my ( $name, $type ) = splice @spec, 0, 2 ) {
        my $options = ref $spec[0] eq 'HASH' ? shift @spec : {};
        push @required, $name unless $options->{optional} || exists $options->{default};
    }
    return @required;
}

sub _describe {
    my ($err) = @_;
    return "$err" unless blessed $err && $err->isa('Error::TypeTiny');

    if ( $err->isa('Error::TypeTiny::Assertion') ) {
        my ($name) = ( $err->varname // '' ) =~ /\{"([^"]+)"\}/;
        my $reason = $err->type->get_message( $err->value );
        return defined $name ? "argument '$name' $reason" : $reason;
    }

    ( my $message = $err->message ) =~ s/\bparameter(s?)\b/argument$1/;
    return lcfirst $message;
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Args - Named argument validation for Infisical::SDK methods

=head1 DESCRIPTION

Internal helper. C<named_args> compiles a L<Type::Params> named signature and
returns a checker that throws an L<Infisical::SDK::Error::Validation> naming
the method and the offending argument. The checker returns the arguments
with every plain value copied as a string, so a number such as C<123456>
reaches the API as C<"123456">.

=head1 FUNCTIONS

=head2 named_args

    my $check = named_args( 'Infisical::SDK::Secrets->get',
        project_id => NonEmptyString,
        version    => PositiveInteger, { optional => 1 },
    );
    my $args = $check->(@_);

=cut
