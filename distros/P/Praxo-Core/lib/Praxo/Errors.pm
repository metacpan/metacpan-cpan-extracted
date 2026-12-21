package Praxo::Errors;

use strict;
use warnings;
use Exporter 'import';
use Scalar::Util qw(blessed refaddr);

our @EXPORT_OK = qw(
    praxo_error error_code attach_secondary secondary_errors
    attach_result_secondary result_secondary_errors
);

my @_string_secondary;
my @_result_secondary;

sub praxo_error {
    my ($code, $message) = @_;
    die bless { code => $code, message => $message }, 'Praxo::Errors::Error';
}

sub error_code {
    my ($error) = @_;
    return '' unless blessed($error) && $error->isa('Praxo::Errors::Error');
    return $error->{code} // '';
}

sub _same_error {
    my ($left, $right) = @_;
    return 1 if !defined($left) && !defined($right);
    return 0 unless defined($left) && defined($right);
    return refaddr($left) == refaddr($right) if ref($left) && ref($right);
    return $left eq $right if !ref($left) && !ref($right);
    return 0;
}

sub attach_secondary {
    my ($primary, $secondary) = @_;
    return $primary unless defined $secondary;
    return $primary if _same_error($primary, $secondary);
    if (ref($primary)) {
        my $existing = eval { $primary->{secondary_errors} };
        if (ref($existing) eq 'ARRAY' || !defined($existing)) {
            $existing = [] unless defined $existing;
            for my $item (@$existing) {
                return $primary if _same_error($item, $secondary);
            }
            push @$existing, $secondary;
            my $stored = eval {
                $primary->{secondary_errors} = $existing;
                1;
            };
            return $primary if $stored;
        }
    }
    my $key = ref($primary) ? refaddr($primary) : $primary;
    for my $entry (@_string_secondary) {
        if (_same_error($entry->{key}, $key)) {
            for my $item (@{ $entry->{errors} }) {
                return $primary if _same_error($item, $secondary);
            }
            push @{ $entry->{errors} }, $secondary;
            return $primary;
        }
    }
    push @_string_secondary, {
        key => $key,
        primary => $primary,
        errors => [$secondary],
    };
    return $primary;
}

sub secondary_errors {
    my ($primary) = @_;
    return [] unless defined $primary;
    if (ref($primary)) {
        my $existing = eval { $primary->{secondary_errors} };
        return [ @$existing ] if ref($existing) eq 'ARRAY';
    }
    my $key = ref($primary) ? refaddr($primary) : $primary;
    for my $entry (@_string_secondary) {
        return [ @{ $entry->{errors} } ]
            if _same_error($entry->{key}, $key);
    }
    return [];
}

sub attach_result_secondary {
    my ($result, $secondary) = @_;
    return $result unless defined $secondary;
    my $key = ref($result) ? refaddr($result) : "$result";
    for my $entry (@_result_secondary) {
        if ($entry->{key} eq $key) {
            for my $item (@{ $entry->{errors} }) {
                return $result if _same_error($item, $secondary);
            }
            push @{ $entry->{errors} }, $secondary;
            return $result;
        }
    }
    push @_result_secondary, {
        key => $key,
        result => $result,
        errors => [$secondary],
    };
    return $result;
}

sub result_secondary_errors {
    my ($result) = @_;
    return [] unless defined $result;
    my $key = ref($result) ? refaddr($result) : "$result";
    for my $entry (@_result_secondary) {
        return [ @{ $entry->{errors} } ] if $entry->{key} eq $key;
    }
    return [];
}

package Praxo::Errors::Error;

use overload '""' => sub { $_[0]->{message} }, fallback => 1;

sub secondary_errors {
    return Praxo::Errors::secondary_errors($_[0]);
}

sub add_secondary {
    my ($self, $error) = @_;
    Praxo::Errors::attach_secondary($self, $error);
    return $self;
}

1;
