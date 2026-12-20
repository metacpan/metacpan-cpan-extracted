# NAME

Net::DNS::Paranoid - paranoid dns resolver

# SYNOPSIS

    my $dns = Net::DNS::Paranoid->new();
    $dns->blocked_hosts([
        'mixi.jp',
        qr{\.dev\.example\.com$},
    ]);
    $dns->whitelisted_hosts([
        'twitter.com',
    ]);
    my ($addrs, $errmsg) = $dns->resolve('mixi.jp');
    if ($addrs) {
        print @$addrs, $/;
    } else {
        die $errmsg;
    }

# DESCRIPTION

This is a wrapper module for Net::DNS.

This module detects IP address / host names for internal servers.

# METHODS

- `my $dns = Net::DNS::Paranoid->new(%args)`

    Create new instance with following parameters:

    - timeout

        DNS lookup timeout in secs.

        Default: 15 sec.

    - blocked\_hosts: ArrayRef\[Str|RegExp|Code\]

        List of blocked hosts in string, regexp or coderef.

    - whitelisted\_hosts: ArrayRef\[Str|RegExp|Code\]

        List of white listed hosts in string, regexp or coderef.

    - resolver: Net::DNS::Resolver

        DNS resolver object, have same interface as Net::DNS::Resolver.

- `my ($addrs, $err) = $dns->resolve($name[, $start_time[, $timeout]])`

    Resolve a host name using DNS. If it's bad host, then returns $addrs as undef, and $err is the reason in string.

    On success, `$addrs` is an ArrayRef of IP addresses. A records are looked up
    first; if there are none, AAAA records are looked up and IPv6 addresses (in
    the canonical RFC 5952 form) are returned instead. So for a dual-stack host
    you get IPv4 addresses only, and code that passes `$addrs->[0]` to
    `Socket::inet_aton` keeps working. Code that wants to connect to IPv6-only
    hosts must handle IPv6 addresses (e.g. with `Socket::inet_pton`).

    Only global unicast IPv6 addresses (`2000::/3`) are accepted, minus
    `2001::/23`, `2001:db8::/32`, `2002::/16` (6to4) and `3fff::/20`. This
    rejects loopback, IPv4-mapped and NAT64 addresses, unique local, link-local
    and multicast addresses, among others. If any A or AAAA record in the answer
    points to a rejected address, the whole lookup fails. Both A and AAAA records
    are always checked, even when only IPv4 addresses are returned.

    Always connect to one of the returned addresses. Resolving the host name
    again (e.g. by passing it to your HTTP client) allows DNS rebinding attacks.

    $start\_time is a time to start your operation. Timeout value was counted from it.
    Default value is time().

    $timeout is a timeout value. Default value is `$dns-`timeout>.

# USE WITH Furl

You can use [Net::DNS::Paranoid](https://metacpan.org/pod/Net%3A%3ADNS%3A%3AParanoid) with Furl!

    use Furl::HTTP;
    use Net::DNS::Paranoid;

    my $resolver = Net::DNS::Paranoid->new();
    my $furl = Furl->new(
        inet_aton => sub {
            my ($host, $errmsg) = $resolver->resolve($_[0], time(), $_[1]);
            die $errmsg unless $host;
            Socket::inet_aton($host->[0]);
        }
    );

# USE WITH LWP

I shipped [LWPx::ParanoidHandler](https://metacpan.org/pod/LWPx%3A%3AParanoidHandler) to wrap this module.
Please use it.

# THANKS TO

Most of code was taken from [LWPx::ParanoidAgent](https://metacpan.org/pod/LWPx%3A%3AParanoidAgent).

# AUTHOR

Tokuhiro Matsuno < tokuhirom @A gmail DOT. com>

# LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
