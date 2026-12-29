use strict;
use warnings;
use Test::Lib;
use Test::Net::SAML2;
use File::Temp qw(tempdir);
use MIME::Base64 qw(encode_base64);
use POSIX qw(strftime);
use XML::LibXML;

use Net::SAML2::Binding::POST;
use Net::SAML2::Protocol::Assertion;
use XML::Enc;
use XML::Sig;

# XSW via an encrypted Assertion that contains a signed message.
#
# XML::Sig's verify is true when one signature in the XML is good and the
# others reference nothing.  A forged Assertion that carries a genuinely
# signed message of the IdP in its <saml:Advice> therefore "verified",
# and the trust was credited to the forged Assertion because a worthless
# Signature elsewhere named its ID.  Encryption hides that ID until after
# the first check of the document.  A signature must only ever vouch for
# the element that contains it.

my $dir = tempdir(CLEANUP => 1);
for my $who (qw(idp sp atk)) {
    system("openssl genrsa -out $dir/$who.key 2048 2>/dev/null") == 0
        or die "$who keygen";
    system("openssl req -new -x509 -key $dir/$who.key -out $dir/$who.crt "
         . "-days 1 -subj '/CN=Test $who' 2>/dev/null") == 0
        or die "$who certgen";
}
my ($idp_key, $idp_crt) = ("$dir/idp.key", "$dir/idp.crt");
my ($sp_key,  $sp_crt)  = ("$dir/sp.key",  "$dir/sp.crt");
my $idp_pem = do { local (@ARGV, $/) = ($idp_crt); <> };

my $ACS     = 'http://sp.test/saml/post';
my $SUCCESS = 'urn:oasis:names:tc:SAML:2.0:status:Success';
my $DENIED  = 'urn:oasis:names:tc:SAML:2.0:status:Responder';

sub make_assertion {
    my %p = (signature => '', advice => '', authn => '', @_);
    my $now = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime(time - 60));
    my $exp = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime(time + 3600));
    my $advice = $p{advice} ? "<saml:Advice>$p{advice}</saml:Advice>" : '';

    return <<"XML";
<saml:Assertion xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                ID="$p{id}" Version="2.0" IssueInstant="$now">
  <saml:Issuer>http://idp.test/idp</saml:Issuer>$p{signature}
  <saml:Subject>
    <saml:NameID>$p{nameid}</saml:NameID>
    <saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">
      <saml:SubjectConfirmationData NotOnOrAfter="$exp" Recipient="$ACS"/>
    </saml:SubjectConfirmation>
  </saml:Subject>
  <saml:Conditions NotBefore="$now" NotOnOrAfter="$exp">
    <saml:AudienceRestriction>
      <saml:Audience>http://sp.test</saml:Audience>
    </saml:AudienceRestriction>
  </saml:Conditions>
  $advice
  <saml:AuthnStatement AuthnInstant="$now" SessionIndex="_sess_$p{id}">$p{authn}</saml:AuthnStatement>
</saml:Assertion>
XML
}

sub make_response {
    my %p = (id => '_resp_1', status => $SUCCESS, signature => '', inner => '', @_);
    my $now = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime());
    return <<"XML";
<samlp:Response xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"
                xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                ID="$p{id}" InResponseTo="_req_1" Version="2.0"
                IssueInstant="$now" Destination="$ACS">
  <saml:Issuer>http://idp.test/idp</saml:Issuer>$p{signature}
  <samlp:Status><samlp:StatusCode Value="$p{status}"/></samlp:Status>
  $p{inner}
</samlp:Response>
XML
}

# Sign the root element only, with its Signature right after its Issuer
sub sign_root {
    my ($xml, $key, $crt) = @_;
    my ($id) = $xml =~ /\bID="([^"]+)"/;
    my $signed = XML::Sig->new({
        x509               => 1,
        key                => $key // $idp_key,
        cert               => $crt // $idp_crt,
        no_xml_declaration => 1,
        id_attr            => "//*[\@ID='$id']",
    })->sign($xml);

    # XML::Sig appends it, so it is the last one.  The digest does not
    # depend on where it is.
    $signed =~ s{(<dsig:Signature\b(?:(?!<dsig:Signature\b).)*</dsig:Signature>)(\s*</[\w:]+>\s*)\z}{$2}s
        or die "no Signature at the end";
    my $sig = $1;
    $signed =~ s{(</saml:Issuer>)}{$1$sig};
    return $signed;
}

# Encrypt for the SP, which takes only its public certificate.  $clear is
# put in the <xenc:EncryptedData>, which is gone after decryption.
sub encrypt {
    my ($xml, $clear) = @_;
    my $enc = XML::Enc->new({
        cert               => $sp_crt,
        no_xml_declaration => 1,
    })->encrypt($xml);
    $enc =~ s{(</xenc:EncryptedData>\s*)\z}{$clear$1}
        or die "no EncryptedData" if $clear;
    return "<saml:EncryptedAssertion>$enc</saml:EncryptedAssertion>";
}

# A worthless Signature: that of a signed message, naming another ID
sub worthless_signature {
    my ($signed, $id) = @_;
    my ($sig) = $signed =~ m{(<dsig:Signature\b.*?</dsig:Signature>)}s
        or die "no Signature";
    $sig =~ s{URI="#[^"]+"}{URI="#$id"} or die "no Reference";
    return $sig;
}

sub forge {
    my ($message, %p) = @_;
    my $evil = make_assertion(
        id        => '_evil',
        nameid    => 'admin@example',
        advice    => $message,
        signature => $p{assertion_names}
            ? worthless_signature($message, $p{assertion_names}) : '',
    );
    return make_response(
        id        => '_outer',
        inner     => encrypt($evil, $message),
        signature => $p{response_names}
            ? worthless_signature($message, $p{response_names}) : '',
    );
}

sub parse {
    my ($xml, @args) = @_;
    return Net::SAML2::Protocol::Assertion->new_from_xml(
        xml      => $xml,
        key_file => $sp_key,
        @args,
    );
}

my %anchor = (
    cacert    => [ cacert    => $idp_crt ],
    cert_text => [ cert_text => $idp_pem ],
);

my $own = make_assertion(id => '_own', nameid => 'lowuser@example');
my %message = (
    'own signed Assertion' => sign_root($own),
    'own signed Response'  => sign_root(make_response(id => '_ownresp', inner => $own)),
    'signed refusal'       => sign_root(make_response(id => '_no', status => $DENIED)),
);

for my $anchor (sort keys %anchor) {
    my @anchor = @{ $anchor{$anchor} };

    # What an IdP really sends keeps working
    my $signed = sign_root($own);
    my %genuine = (
        'encrypted signed Assertion' =>
            make_response(inner => encrypt($signed)),
        'encrypted signed Assertion in a signed Response' =>
            sign_root(make_response(inner => encrypt($signed))),
        'signed Assertion in a signed Response' =>
            sign_root(make_response(inner => $signed)),
        'Assertion in a signed Response' =>
            sign_root(make_response(inner => $own)),
    );
    for my $name (sort keys %genuine) {
        my $a = eval {
            parse($genuine{$name}, @anchor, require_signed_assertion => 1);
        };
        is($a && $a->nameid, 'lowuser@example', "$anchor: $name is accepted")
            or diag $@;
    }

    # A genuine Assertion may contain another signed one: the identity is
    # that of the outer one
    my $nested = sign_root(make_assertion(
        id     => '_outer_genuine',
        nameid => 'lowuser@example',
        advice => sign_root(make_assertion(id => '_adv', nameid => 'other@example')),
    ));
    {
        my $a = eval {
            parse(make_response(inner => encrypt($nested)), @anchor,
                require_signed_assertion => 1);
        };
        is($a && $a->nameid, 'lowuser@example',
            "$anchor: signed Assertion with a signed Assertion in its Advice")
            or diag $@;
    }

    for my $name (sort keys %message) {
        for my $strict (0, 1) {
            for my $where (
                [ response_names  => '_evil' ],
                [ response_names  => '_evil', assertion_names => '_nobody' ],
                [ assertion_names => '_evil' ],
                [ assertion_names => '_nobody' ],
            ) {
                my $xml  = forge($message{$name}, @$where);
                my $a    = eval {
                    # The clear copy of the message satisfies the binding
                    my $checked = Net::SAML2::Binding::POST->new(@anchor)
                        ->handle_response(encode_base64($xml));
                    parse($checked, @anchor, require_signed_assertion => $strict);
                };
                my $got = $a ? $a->nameid : '';
                isnt($got, 'admin@example',
                    "$anchor: forged Assertion with $name in its Advice is not "
                  . "trusted (@$where, require_signed_assertion => $strict)");
                # Without the signature it needs, it is refused outright
                ok(!$a, '... but refused')
                    if $strict || $name eq 'signed refusal';
            }
        }
    }
}

# Two messages: one in the clear, for the first check of the document, and
# one in the Advice of the forged Assertion
for my $anchor (sort keys %anchor) {
    my @anchor = @{ $anchor{$anchor} };
    my $login = sub {
        sign_root(make_assertion(id => $_[0], nameid => 'lowuser@example'));
    };
    my $refusal = sub {
        sign_root(make_response(id => $_[0], status => $DENIED));
    };
    my ($login1, $login2) = map { $login->("_login$_") } 1, 2;
    my ($no1, $no2)       = map { $refusal->("_no$_") } 1, 2;
    my $evil = sub {
        make_assertion(id => '_evil', nameid => 'admin@example', advice => $_[0]);
    };
    my $worthless = worthless_signature($login1, '_evil');

    my %attack = (
        'two refusals' => make_response(
            signature => "<samlp:Extensions>$no1</samlp:Extensions>$worthless",
            inner     => encrypt($evil->($no2))),
        'two sign-ins, clear one first' => make_response(
            signature => $worthless,
            inner     => $login1 . encrypt($evil->($login2))),
        'two sign-ins, clear one last' => make_response(
            signature => $worthless,
            inner     => encrypt($evil->($login2)) . $login1),
        'two sign-ins, both encrypted' => make_response(
            signature => $worthless,
            inner     => encrypt($login1, $no1) . encrypt($evil->($login2))),
        'two sign-ins, forged one encrypted twice' => make_response(
            signature => $worthless,
            inner     => $login1 . encrypt(
                '<saml:EncryptedAssertion xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion">'
              . (encrypt($evil->($login2)) =~ s{^<saml:EncryptedAssertion>}{}r))),
        'two sign-ins, not in an EncryptedAssertion' => make_response(
            signature => $worthless,
            inner     => $login1
              . (encrypt($evil->($login2)) =~ s{</?saml:EncryptedAssertion>}{}gr)),
    );
    for my $name (sort keys %attack) {
        my $a = eval { parse($attack{$name}, @anchor) };
        isnt($a && $a->nameid, 'admin@example',
            "$anchor: $name: forged Assertion is not trusted");

        $a = eval { parse($attack{$name}, @anchor, require_signed_assertion => 1) };
        my $err = $@;
        ok(!$a, "$anchor: $name: refused with require_signed_assertion => 1");
        like($err, qr/Decrypted assertion has no signature|Assertion found by decrypting twice/,
            '... because the forged Assertion is not signed');
    }

    # Every Assertion is signed: nothing to refuse
    my $a = eval {
        parse(make_response(inner => $login1 . encrypt($login2)), @anchor,
            require_signed_assertion => 1);
    };
    is($a && $a->nameid, 'lowuser@example',
        "$anchor: signed Assertion next to an encrypted signed one is accepted")
        or diag $@;
}

# What is read from the AuthnStatement is that of the trusted Assertion,
# not that of an unsigned one next to it
{
    my $authn = sub {
        my ($address, $class) = @_;
        return qq{<saml:SubjectLocality Address="$address"/>}
             . "<saml:AuthnContext><saml:AuthnContextClassRef>$class"
             . "</saml:AuthnContextClassRef></saml:AuthnContext>";
    };
    my $genuine = sign_root(make_assertion(
        id     => '_own',
        nameid => 'lowuser@example',
        authn  => $authn->('192.0.2.1', 'urn:test:Password'),
    ));
    my $forged = make_assertion(
        id     => '_evil',
        nameid => 'admin@example',
        authn  => $authn->('192.0.2.66', 'urn:test:MFA'),
    );

    my %order = (first => $forged . $genuine, last => $genuine . $forged);
    for my $order (sort keys %order) {
        my $a = eval {
            parse(make_response(inner => $order{$order}), cacert => $idp_crt);
        };
        is($a && $a->nameid, 'lowuser@example',
            "unsigned Assertion $order: NameID of the signed one") or diag $@;
        is($a && $a->contextclass_authncontextclassref, 'urn:test:Password',
            '... and its AuthnContextClassRef');
        is($a && $a->subjectlocality_address, '192.0.2.1',
            '... and its SubjectLocality');
        my $context = $a && $a->authnstatement_authncontext;
        is($context && $context->textContent, 'urn:test:Password',
            '... and its AuthnContext');
    }
}

# The Assertion of a Response is where the schema puts it
for my $anchor (sort keys %anchor) {
    my @anchor = @{ $anchor{$anchor} };
    my $guard  = qr/XSW guard: no trusted signature anchors a <saml:Assertion>/;

    # A signed Assertion in the Advice of an unsigned one is not the
    # Assertion of the Response
    throws_ok(
        sub {
            parse(make_response(inner => make_assertion(
                id     => '_evil',
                nameid => 'admin@example',
                advice => $message{'own signed Assertion'},
            )), @anchor);
        },
        $guard,
        "$anchor: signed Assertion in the Advice of an unsigned one is not used");

    # Nor is an Assertion elsewhere in a signed Response
    throws_ok(
        sub {
            parse(sign_root(make_response(
                signature => "<samlp:Extensions>$own</samlp:Extensions>",
            )), @anchor);
        },
        $guard,
        "$anchor: Assertion in the Extensions of a signed Response is not used");

    # A signed Response in an unsigned wrapper keeps its Assertion
    my $a = eval {
        parse(make_response(
            id    => '_outer',
            inner => '<wrapper xmlns="urn:wrapper">'
                   . sign_root(make_response(id => '_inner', inner => $own))
                   . '</wrapper>',
        ), @anchor);
    };
    is($a && $a->nameid, 'lowuser@example',
        "$anchor: Assertion that is a child of the signed Response is used")
        or diag $@;
}

# The other way around: the forged Assertion is in the clear and the
# worthless Signature that names it is what is encrypted.  Any element
# signed by the IdP will do in the Advice, such as its signed metadata.
for my $anchor (sort keys %anchor) {
    my @anchor = @{ $anchor{$anchor} };

    my $metadata = XML::Sig->new({
        x509               => 1,
        key                => $idp_key,
        cert               => $idp_crt,
        no_xml_declaration => 1,
    })->sign(
        '<md:EntityDescriptor xmlns:md="urn:oasis:names:tc:SAML:2.0:metadata"'
      . ' ID="_md" entityID="http://idp.test/idp"><md:IDPSSODescriptor'
      . ' protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol"/>'
      . '</md:EntityDescriptor>');

    my %signed = (
        'signed metadata' => $metadata,
        'signed refusal'  => $message{'signed refusal'},
    );
    for my $name (sort keys %signed) {
        my $worthless = worthless_signature($signed{$name}, '_evil');
        $worthless =~ s{^<dsig:Signature\b}
            {<dsig:Signature xmlns:dsig="http://www.w3.org/2000/09/xmldsig#"}
            unless $worthless =~ /xmlns:dsig=/;

        my $xml = make_response(
            inner => make_assertion(
                id     => '_evil',
                nameid => 'admin@example',
                advice => $signed{$name},
            ) . encrypt($worthless),
        );

        for my $strict (0, 1) {
            my $a = eval {
                # Before decryption the only Signature is the genuine one
                my $checked = Net::SAML2::Binding::POST->new(@anchor)
                    ->handle_response(encode_base64($xml));
                parse($checked, @anchor, require_signed_assertion => $strict);
            };
            my $err = $@;
            ok(!$a, "$anchor: clear forged Assertion with $name in its Advice and "
                  . "an encrypted worthless Signature is refused "
                  . "(require_signed_assertion => $strict)")
                or diag 'accepted as ' . $a->nameid;
            like($err, $strict
                    ? qr/Decrypted assertion has no signature/
                    : qr/XSW guard: no trusted signature anchors a <saml:Assertion>/,
                '... by the expected check');
        }
    }
}

# The forged Assertion has a good signature of its own, by the attacker
for my $anchor (sort keys %anchor) {
    my $message = $message{'own signed Assertion'};
    my $evil = sign_root(
        make_assertion(id => '_evil', nameid => 'admin@example', advice => $message),
        "$dir/atk.key", "$dir/atk.crt");
    my $a = eval {
        parse(make_response(inner => encrypt($evil, $message)),
            @{ $anchor{$anchor} }, require_signed_assertion => 1);
    };
    ok(!$a, "$anchor: Assertion signed by another key is refused, whatever "
          . "signed message is in its Advice");
}

done_testing;
