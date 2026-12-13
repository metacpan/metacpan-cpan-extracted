package HTTP::API::Core::_Query;

use strict;
use warnings;
use Exporter 'import';

# Internal URL query encoding shared by the client, paginator and auth hooks.
# Form bodies use different escaping and undef rules.
our @EXPORT_OK = qw(_append_query _uri_escape);

sub _append_query {
    my ($url, $query) = @_;
    my @pairs;

    for my $key (sort keys %$query) {
        die "query parameter names must be scalars\n" if ref($key) ne '';
        my $value = $query->{$key};
        next if !defined $value;

        my @values;
        if (ref($value) eq 'ARRAY') {
            die "query parameter array values must contain only scalars or undef\n"
                if grep { defined($_) && ref($_) ne '' } @$value;
            @values = grep { defined $_ } @$value;
        }
        elsif (ref($value) ne '') {
            die "query values must be scalars, array references, or undef\n";
        }
        else {
            @values = ($value);
        }

        my $name = _uri_escape($key);
        push @pairs, map { $name . '=' . _uri_escape($_) } @values;
    }

    return $url if !@pairs;

    my $fragment = '';
    if ($url =~ s/(#.*)\z//) {
        $fragment = $1;
    }

    my $separator = index($url, '?') >= 0 ? '&' : '?';
    return $url . $separator . join('&', @pairs) . $fragment;
}

sub _uri_escape {
    my ($value) = @_;
    my $bytes = "$value";
    utf8::encode($bytes) if utf8::is_utf8($bytes);
    $bytes =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord($1))/ge;
    return $bytes;
}

1;
