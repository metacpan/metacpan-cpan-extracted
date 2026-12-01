use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Storage::Tables::EntityProperty;

class Azure::SDK::Storage::Tables::Filter {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);

    field $expression :param :reader;
    field $parameters :param = {};
    field $rendered = undef;

    ADJUST {
        croak 'Table filter expression is required'
            unless defined $expression && !ref $expression && length $expression;
        croak 'Table filter expression must not contain control characters'
            if $expression =~ /[\x00-\x1f\x7f]/;
        croak 'Table filter parameters must be a hash reference'
            unless ref $parameters eq 'HASH';

        my %used;
        while ($expression =~ /\@([A-Za-z_][A-Za-z0-9_]*)/g) {
            $used{$1} = 1;
        }
        for my $name (sort keys %used) {
            croak "Table filter parameter '$name' has no bound value"
                unless exists $parameters->{$name};
        }

        for my $name (keys $parameters->%*) {
            croak "Invalid Table filter parameter name '$name'"
                unless $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
            croak "Table filter parameter '$name' is not used"
                unless $used{$name};
        }

        $rendered = $expression;
        $rendered =~ s/\@([A-Za-z_][A-Za-z0-9_]*)/_literal($1, $parameters->{$1})/ge;
        croak 'Table filter contains an unrecognized parameter placeholder'
            if $rendered =~ /\@/;
    }

    method to_string () {
        return $rendered;
    }

    sub _literal ( $name, $value ) {
        croak "Table filter parameter '$name' has no bound value"
            unless defined $value;
        my $property = blessed($value)
            && $value->isa('Azure::SDK::Storage::Tables::EntityProperty')
            ? $value
            : Azure::SDK::Storage::Tables::EntityProperty->string($value);
        return $property->odata_literal;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::Filter - bound OData filter expression

=head1 DESCRIPTION

Replaces named C<@parameter> placeholders with escaped EDM literals. Expression
structure remains explicit while untrusted values cannot alter it.

=cut