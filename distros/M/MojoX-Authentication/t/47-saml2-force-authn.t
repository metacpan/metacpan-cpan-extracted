use v5.24;
use warnings;
use Test::More;
use FindBin qw< $Bin >;
use lib "$Bin/lib";

eval { require Net::SAML2; Net::SAML2->VERSION(0.86); 1 }
   or plan skip_all => 'Net::SAML2 0.86 not available';

use Mojo::URL;
use Mojo::JSON;
use MIME::Base64 qw< decode_base64 >;
use IO::Uncompress::RawInflate qw< rawinflate $RawInflateError >;
require TestSAML2;

# force_authn asks the Identity Provider to authenticate the user again,
# even if it has a session of its own: it is attribute ForceAuthn of the
# AuthnRequest, which travels deflated and base64-encoded in the
# SAMLRequest parameter of the redirection URL.

sub force_authn_for {
   my (undef, $url) = TestSAML2->new(@_)->idp_login;
   my $request = Mojo::URL->new($url)->query->param('SAMLRequest');
   rawinflate(\decode_base64($request) => \my $xml)
      or die "cannot inflate SAMLRequest: $RawInflateError";
   my ($value) = $xml =~ m{\bForceAuthn="([^"]*)"}mxs;
   return $value // 'absent';
}

isnt force_authn_for(), 'true', 'default: no forced authentication';
is force_authn_for(force_authn => 0), 'false', 'false value: "false"';
is force_authn_for(force_authn => 1), 'true', 'true value: "true"';
is force_authn_for(force_authn => Mojo::JSON::true), 'true',
   'boolean from a JSON configuration: "true"';

done_testing();
