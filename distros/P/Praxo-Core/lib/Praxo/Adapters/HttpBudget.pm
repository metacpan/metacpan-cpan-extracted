package Praxo::Adapters::HttpBudget;

use strict;
use warnings;
use HTTP::Tiny ();

use constant {
    RESPONSE_LIMIT => 16 * 1024 * 1024,
    STREAM_LIMIT => 64 * 1024 * 1024,
    DIAGNOSTIC_LIMIT => 512,
};

sub client {
    my ($class, $timeout, $limit) = @_;
    return HTTP::Tiny->new(
        timeout => $timeout,
        max_size => $limit,
        max_redirect => 0,
    );
}

sub bounded {
    my ($value) = @_;
    $value = '' unless defined $value;
    return length($value) > DIAGNOSTIC_LIMIT
        ? substr($value, 0, DIAGNOSTIC_LIMIT)
        : $value;
}

1;
