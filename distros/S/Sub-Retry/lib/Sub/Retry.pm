package Sub::Retry;
use strict;
use warnings;
use 5.024;
our $VERSION = '0.09';
use parent qw/Exporter/;
use Time::HiRes qw/sleep/;

our @EXPORT = qw/retry/;

sub retry {
    my ( $times, $delay, $code, $retry_if ) = @_;

    # Nobody looks at the return value: neither the caller nor a custom retry_if.
    my $discard = (!defined wantarray) && !$retry_if;

    my $err;
    $retry_if ||= sub { $err };

    my $n = 0;
    while ( $times-- > 0 ) {
        $n++;
        if (wantarray) {
            my @ret = eval { $code->($n) };
            $err = $@;
            unless ($retry_if->(@ret)) {
                return @ret;
            }
        }
        elsif ($discard) {
            eval { $code->($n) };
            $err = $@;
            unless ($retry_if->()) {
                return;
            }
        }
        else {
            my $ret = eval { $code->($n) };
            $err = $@;
            unless ($retry_if->($ret)) {
                return $ret;
            }
        }
        sleep $delay if $times; # Do not sleep in last time
    }
    die $err if $err;
    return;
}

1;
__END__

=encoding utf8

=head1 NAME

Sub::Retry - retry $n times

=head1 SYNOPSIS

    use Sub::Retry;
    use LWP::UserAgent;

    my $ua = LWP::UserAgent->new();
    my $res = retry 3, 1, sub {
        my $n = shift;
        my $res = $ua->post('http://example.com/api/foo/bar');
        die $res->dump if !$res->is_success;
        $res;
    };

=head1 DESCRIPTION

Sub::Retry provides the function named 'retry'.

=head1 FUNCTIONS

=over 4

=item retry($n_times, $delay, \&code [, \&retry_if])

This function calls C<< \&code >>. If the code throws exception, this function retry C<< $n_times >> after C<< $delay >> seconds.

Return value of this function is the return value of C<< \&code >>. This function cares L<wantarray>.

You can also customize the retry condition. In that case C<< \&retry_if >> specify CodeRef. The CodeRef arguments is return value the same. (Default: retry condition is throws exception)

    use Sub::Retry;
    use Cache::Memcached::Fast;

    my $cache = Cache::Memcached::Fast->new(...);
    my $res = retry 3, 1, sub {
        $cache->get('foo');
    }, sub {
        my $res = shift;
        defined $res ? 0 : 1;
    };

The CodeRef receives the return value even if you call C<retry> in void context.
In that case C<< \&code >> is called in scalar context.

If C<< \&code >> dies, the CodeRef gets no return value (C<undef>, or an empty
list in list context) and the exception is in C<$@>. Return true to retry; if
you return false, the exception is discarded. So check C<$@> before you use the
return value:

    sub { $@ || $_[0]->code == 401 }

If every attempt is judged a failure, C<retry> throws the exception from the
last attempt if it died. Otherwise (C<< \&retry_if >> kept returning true even
though the code did not die) it returns C<undef>, or an empty list in list
context; the return value of the last attempt is B<not> returned. If you need
it, keep it yourself:

    my $last;
    my $res = retry 3, 1, sub {
        $last = $ua->get($url);
    }, sub {
        my $res = shift;
        !$res->is_success;
    };
    die "giving up: " . $last->status_line unless $res;

=back

=head1 AUTHOR

Tokuhiro Matsuno E<lt>tokuhirom AAJKLFJEF GMAIL COME<gt>

=head1 LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
