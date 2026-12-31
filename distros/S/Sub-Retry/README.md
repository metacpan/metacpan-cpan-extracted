# NAME

Sub::Retry - retry $n times

# SYNOPSIS

    use Sub::Retry;
    use LWP::UserAgent;

    my $ua = LWP::UserAgent->new();
    my $res = retry 3, 1, sub {
        my $n = shift;
        my $res = $ua->post('http://example.com/api/foo/bar');
        die $res->dump if !$res->is_success;
        $res;
    };

# DESCRIPTION

Sub::Retry provides the function named 'retry'.

# FUNCTIONS

- retry($n\_times, $delay, \\&code \[, \\&retry\_if\])

    This function calls `\&code`. If the code throws exception, this function retry `$n_times` after `$delay` seconds.

    Return value of this function is the return value of `\&code`. This function cares [wantarray](https://metacpan.org/pod/wantarray).

    You can also customize the retry condition. In that case `\&retry_if` specify CodeRef. The CodeRef arguments is return value the same. (Default: retry condition is throws exception)

        use Sub::Retry;
        use Cache::Memcached::Fast;

        my $cache = Cache::Memcached::Fast->new(...);
        my $res = retry 3, 1, sub {
            $cache->get('foo');
        }, sub {
            my $res = shift;
            defined $res ? 0 : 1;
        };

    The CodeRef receives the return value even if you call `retry` in void context.
    In that case `\&code` is called in scalar context.

    If `\&code` dies, the CodeRef gets no return value (`undef`, or an empty
    list in list context) and the exception is in `$@`. Return true to retry; if
    you return false, the exception is discarded. So check `$@` before you use the
    return value:

        sub { $@ || $_[0]->code == 401 }

    If every attempt is judged a failure, `retry` throws the exception from the
    last attempt if it died. Otherwise (`\&retry_if` kept returning true even
    though the code did not die) it returns `undef`, or an empty list in list
    context; the return value of the last attempt is **not** returned. If you need
    it, keep it yourself:

        my $last;
        my $res = retry 3, 1, sub {
            $last = $ua->get($url);
        }, sub {
            my $res = shift;
            !$res->is_success;
        };
        die "giving up: " . $last->status_line unless $res;

# AUTHOR

Tokuhiro Matsuno &lt;tokuhirom AAJKLFJEF GMAIL COM>

# LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
