use warnings;
use Test::More;
use strict;
use MIME::Base64;

require 't/test-lib.pm';

# Non-regression test for #3806: a trustedDomains entry starting with a dot
# ("example.com and its subdomains") must only match host name labels. A
# URL such as https://evil.tld?.example.com has "evil.tld" as host, even if
# the raw string ends with the trusted domain.

my $res;
my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel       => 'error',
            useSafeJail    => 1,
            trustedDomains =>
              '.example.com *.example.net example.org ported.example.com:8443',
        }
    }
);

my $p = $client->p;

# Legitimate hosts must still be trusted
ok( $p->isTrustedUrl('https://example.com/'),
    'Domain itself is trusted (leading dot)' );
ok( $p->isTrustedUrl('https://app.example.com/path?foo=bar'),
    'Subdomain is trusted (leading dot)' );
ok( $p->isTrustedUrl('http://deep.app.example.com/'),
    'Deep subdomain is trusted (leading dot)' );
ok( $p->isTrustedUrl('https://app.example.net/'),
    'Subdomain is trusted (wildcard)' );
ok( $p->isTrustedUrl('https://example.org'),
    'Plain domain is trusted' );
ok( $p->isTrustedUrl('https://app.example.com:8443/'),
    'Trusted host with a port' );
ok( $p->isTrustedUrl('https://APP.EXAMPLE.COM/'),
    'Host matching is case-insensitive' );
ok( $p->isTrustedUrl('https://foo_bar.example.com/'),
    'Underscore in a subdomain is trusted (leading dot)' );
ok( $p->isTrustedUrl('https://foo_bar.example.net/'),
    'Underscore in a subdomain is trusted (wildcard)' );
ok( $p->isTrustedUrl('https://ported.example.com/'),
    'A trustedDomains entry with a port is accepted as a host' );

# The URL must be parsed: the host, not the raw string, is checked
ok( !$p->isTrustedUrl('https://evil.tld?.example.com/'),
    '? after a trusted suffix is refused' );
ok( !$p->isTrustedUrl('https://evil.tld#.example.com/'),
    '# after a trusted suffix is refused' );
ok( !$p->isTrustedUrl('https://evil.tld@.example.com/'),
    '@ after a trusted suffix is refused' );
ok( !$p->isTrustedUrl('https://evil.tld\@example.com/'),
    'Backslash before @ is refused' );
ok( !$p->isTrustedUrl('https://user:pass@example.com/'),
    'Userinfo is refused' );
ok( !$p->isTrustedUrl('https://evil.tld\.example.com/'),
    '\\ after a trusted suffix is refused' );
ok( !$p->isTrustedUrl('https://evil.tld/.example.com/'),
    '/ after a trusted suffix is refused' );
ok( !$p->isTrustedUrl('https://evilexample.com/'),
    'Suffixed host is refused' );
ok( !$p->isTrustedUrl('https://example.com.evil.tld/'),
    'Trusted domain as a prefix is refused' );
ok( !$p->isTrustedUrl('ftp://example.com/'),
    'Non http(s) scheme is refused' );
ok( !$p->isTrustedUrl('//example.com/'),
    'Protocol-relative URL is refused' );

# controlUrl must reject the malicious URL (PE_UNPROTECTEDURL)
ok(
    $res = $client->_get(
        '/',
        query => 'url=' . encode_base64( 'https://evil.tld?.example.com/', '' ),
        accept => 'text/html',
    ),
    'Portal request with a URL disguised as trusted'
);
expectPortalError( $res, 109, 'Rejected with PE_UNPROTECTEDURL' );

clean_sessions();

done_testing();
