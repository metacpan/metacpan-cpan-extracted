#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Mail Builder - t/13_security.t
## Test suite for Mail::Make addressing security issues
##----------------------------------------------------------------------------
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use Email::Address::XS;
    use IPC::Run ();
    use MIME::Base64 ();
    use Module::Generic::File;
    use Net::SMTP;
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

BEGIN
{
    use_ok( 'Mail::Make' ) or BAIL_OUT( 'Unable to load Mail::Make' );
    use_ok( 'Mail::Make::GPG' ) or BAIL_OUT( 'Unable to load Mail::Make::GPG' );
    use_ok( 'Mail::Make::SMIME' ) or BAIL_OUT( 'Unable to load Mail::Make::SMIME' );
};

{
    package
        Local::SMTP;  # Hide from CPAN
    use parent -norequire, 'Net::SMTP';
    sub mail { $_[0]->{from} = $_[1]; return(1); }
    sub to { my $self = shift( @_ ); $self->{to} = [ @_ ]; return(1); }
    sub data { $_[0]->{data} = $_[1]; return(1); }
}

# NOTE: CVE-2026-149785: validated SMTP envelope
subtest 'CVE-2026-149785: validated SMTP envelope' => sub
{
    my $smtp = bless( {}, 'Local::SMTP' );
    my $mail = Mail::Make->new
        ->from( q{"Sender <other@example.test>" <sender@example.test>} )
        ->to( q{"Alice <other@example.test>" <alice@example.test>} )
        ->to( 'bob@example.test, Carol <carol@example.test>' )
        ->cc( 'Group: dave@example.test, erin@example.test;' )
        ->bcc( 'hidden@example.test' )->plain( "Test\n" );
    ok( $mail, 'Valid mailbox lists accepted' ) or return;
    my $rv = $mail->smtpsend( Host => $smtp );
    ok( $rv, 'SMTP send succeeds' ) or return;
    is( $smtp->{from}, 'sender@example.test', 'Only the actual sender mailbox is used' );
    is_deeply( $smtp->{to}, [ qw( alice@example.test bob@example.test carol@example.test dave@example.test erin@example.test hidden@example.test ) ], 'Only actual recipient mailboxes are used' );
    unlike( $smtp->{data}, qr/^Bcc:/mi, 'Bcc excluded from DATA' );
    is( scalar( $mail->bcc ), 'hidden@example.test', 'Bcc envelope is preserved' );
    my $invalid = Mail::Make->new;
    ok( !defined( $invalid->to( 'Alice <a@example.test> <b@example.test>' ) ), 'Malformed mailbox rejected' );
    my @invalid = $mail->smtpsend( Host => bless( {}, 'Local::SMTP' ), To => 'invalid, a@example.test' );
    is( scalar( @invalid ), 0, 'Malformed SMTP override returns an empty list' );
    my $unsafe = bless( {}, 'Local::SMTP' );
    ok( !defined( $mail->smtpsend( Host => $unsafe, To => q{"<other@example.test>"@example.test} ) ), 'Unsafe secondary SMTP parsing rejected' );
    ok( !exists( $unsafe->{to} ), 'No SMTP transaction was started' );
    my $override = bless( {}, 'Local::SMTP' );
    ok( $mail->smtpsend( Host => $override, MailFrom => '<>', To => 'test@example.test', Cc => [], Bcc => [] ), 'Explicit null reverse path supported' );
    is( $override->{from}, '<>', 'Null reverse path retained' );
};

# NOTE: CVE-2026-149788: independent MIME assembly
subtest 'CVE-2026-149788: independent MIME assembly' => sub
{
    my $mail = Mail::Make->new->from( 'sender@example.test' )->to( 'alice@example.test' )->bcc( 'hidden@example.test' )->subject( 'Test' )->plain( "Test\n" );
    my $preview = $mail->as_string;
    like( $preview, qr/^Bcc:/mi, 'Preview contains the envelope Bcc header' );
    ok( !$mail->{_parts}->[0]->headers->exists( 'Bcc' ), 'Stored body has no Bcc header' );
    ok( !$mail->{_parts}->[0]->headers->exists( 'From' ), 'Stored body has no From header' );
    $mail->attach( data => "data\n", type => 'text/csv', filename => 'test.csv' );
    my $smtp = bless( {}, 'Local::SMTP' );
    ok( $mail->smtpsend( Host => $smtp ), 'Send after preview and attachment succeeds' );
    unlike( $smtp->{data}, qr/^Bcc:/mi, 'No Bcc in any MIME part' );
    is_deeply( $smtp->{to}, [ 'alice@example.test', 'hidden@example.test' ], 'Bcc recipient retained' );
    my $mail2 = Mail::Make->new->from( 'sender@example.test' )->to( 'alice@example.test' )->bcc( 'hidden@example.test' )->html( '<p>Test</p>' );
    ok( $mail2->as_string, 'HTML-only preview' );
    $mail2->plain( "Test\n" );
    my $smtp2 = bless( {}, 'Local::SMTP' );
    ok( $mail2->smtpsend( Host => $smtp2 ), 'Send after adding alternative body' );
    unlike( $smtp2->{data}, qr/^Bcc:/mi, 'No Bcc in alternative MIME part' );
};

# NOTE: CVE-2026-149787: GPG argument boundary
subtest 'CVE-2026-149787: GPG argument boundary' => sub
{
    my $gpg = Mail::Make::GPG->new( auto_fetch => 1, keyserver => 'hkps://keys.example.test', gpg_bin => 'gpg' );
    my @calls;
    no warnings 'redefine';
    local *IPC::Run::run = sub{ push( @calls, [ @{$_[0]} ] ); return(1); };
    ok( $gpg->_maybe_fetch_keys( [ '-test@example.test', 'normal@example.test' ] ), 'Key lookup succeeds' );
    is( scalar( @calls ), 2, 'One lookup per recipient' );
    is_deeply( [ @{$calls[0]}[-3..-1] ], [ '--locate-keys', '--', '-test@example.test' ], 'Option parsing ends before recipient argument' );
    is_deeply( [ @{$calls[1]}[-3..-1] ], [ '--locate-keys', '--', 'normal@example.test' ], 'Ordinary recipient still works' );
};

# NOTE: CVE-2026-149790: MIME filename parameter
subtest 'CVE-2026-149790: MIME filename parameter' => sub
{
    my $filename = q{"invoice.pdf"; name="invoice.exe"};
    my $part = Mail::Make::Entity->build( data => 'PDF', type => 'application/pdf', filename => $filename );
    ok( $part, 'Attachment constructed' ) or return;
    my $ct = Mail::Make::Headers::ContentType->new( scalar( $part->headers->get( 'Content-Type' ) ) );
    my $cd = $part->headers->get( 'Content-Disposition' );
    like( "$ct", qr/name\*=UTF-8''/i, 'Content-Type uses RFC 2231' );
    unlike( "$ct", qr/;\s*name="invoice\.exe"/i, 'No injected MIME parameter' );
    is( "$ct", $ct->as_string, 'Stable Content-Type representation' );
    is( $ct->name, $filename, 'Original name round trip' );
    like( $cd, qr/filename\*=UTF-8''%22invoice\.pdf%22%3B%20name%3D%22invoice\.exe%22/i, 'Disposition filename remains safely encoded' );
    $ct->name( 'regular.pdf' );
    unlike( "$ct", qr/name\*=/i, 'Replacing name removes previous extended parameter' );
    like( "$ct", qr/name=regular\.pdf|name="regular\.pdf"/i, 'Regular filename remains supported' );
    $ct->name( undef );
    unlike( "$ct", qr/;\s*name\*?=/i, 'Removing name clears both representations' );
    my $zero = Mail::Make::Entity->build( data => 'PDF', type => 'application/pdf', filename => '0' );
    ok( $zero, 'False-valued but defined filename accepted' );
};

# NOTE: CVE-2026-149789: private encoded attachment and cleanup
subtest 'CVE-2026-149789: private encoded attachment and cleanup' => sub
{
    my $dir = Module::Generic::File->tmpdir( auto_remove => 1 );
    ok( $dir, 'Test directory created' ) or return;
    local $ENV{TMPDIR} = "$dir";
    my $source = $dir->child( 'source.pdf' );
    $source->save( "PRIVATE-ATTACHMENT\n" );
    my $old_umask = umask( 0000 );
    my $part = Mail::Make::Entity->build( path => "$source", type => 'application/pdf' );
    my $encoded = $part && $part->encode_body;
    umask( $old_umask );
    ok( $encoded, 'File-backed body encoded' ) or return;
    my $path = "" . $part->body->path;
    isnt( $path, "$source", 'Encoded body has a separate file' );
    is( (stat( $path ))[2] & 0777, 0600, 'Encoded file created with private mode under umask 000' );
    my $content = $part->body->as_string;
    is( MIME::Base64::decode_base64( $$content ), "PRIVATE-ATTACHMENT\n", 'Encoded content round trip' );
    ok( $part->as_string, 'Encoded body can be serialised repeatedly' );
    undef( $encoded );
    undef( $part );
    ok( !-e $path, 'Encoded file removed when body is released' );
    ok( -e "$source", 'Original attachment retained' );
    # An encoder failure must not leave a temporary copy or destroy the source.
    my $failed_part = Mail::Make::Entity->build( path => "$source", type => 'application/pdf' );
    {
        no warnings 'redefine';
        local *Mail::Make::Stream::Base64::encode = sub
        {
            my( $encoder, $from, $to ) = @_;
            print( $to "partial output" );
            return( $encoder->error( 'Injected encoding failure' ) );
        };
        my $rv = $failed_part->encode_body;
        ok( !defined( $rv ), 'Injected encoding failure is reported' );
    }
    my @remaining = glob( "$dir/*" );
    is_deeply( \@remaining, [ "$source" ], 'No temporary encoded file remains after failure' );
    is( "" . $failed_part->body->path, "$source", 'Source body remains available for retry' );
    ok( $failed_part->encode_body, 'Encoding can be retried after failure' );
};

# NOTE: CVE-2026-149786: Bcc removed before S/MIME protection
subtest 'CVE-2026-149786: Bcc removed before S/MIME protection' => sub
{
    my $mail = Mail::Make->new->from( 'sender@example.test' )->to( 'alice@example.test' )->bcc( 'hidden@example.test' )->bcc( 'second@example.test' )->plain( "Test\nBcc: literal body text\n" );
    my $smime = Mail::Make::SMIME->new;
    my $raw = $smime->_serialise_for_smime( $mail );
    ok( defined( $raw ), 'Pre-cryptographic serialisation succeeds' ) or return;
    my( $header, $body ) = split( /\r\n\r\n/, $raw, 2 );
    unlike( $header, qr/^Bcc:/mi, 'All outer Bcc fields removed before cryptography' );
    like( $body, qr/Bcc: literal body text/, 'Body content not filtered' );
    like( scalar( $mail->bcc ), qr/hidden\@example\.test/, 'Original envelope retained' );
    SKIP:
    {
        skip( 'Crypt::SMIME and openssl required for local cryptographic tests', 1 ) unless( eval{ require Crypt::SMIME; require File::Which; File::Which::which( 'openssl' ) } );
        my $dir = Module::Generic::File->tmpdir( auto_remove => 1 );
        chmod( 0700, "$dir" );
        my $cert = $dir->child( 'cert.pem' );
        my $key  = $dir->child( 'key.pem' );
        my( $out, $err );
        my $generated = IPC::Run::run( [ scalar( File::Which::which( 'openssl' ) ), qw( req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=Local-Test -keyout ), "$key", '-out', "$cert" ], \undef, \$out, \$err );
        ok( $generated, 'Local test certificate generated' ) or do{ diag( $err ); return; };
        my $cert_pem = '' . $cert->load;
        my $key_pem = '' . $key->load;
        foreach my $method ( qw( smime_sign smime_encrypt smime_sign_encrypt ) )
        {
            my $protected = $mail->$method( Cert => "$cert", Key => "$key", RecipientCert => "$cert" );
            ok( $protected, "$method succeeds" ) or next;
            my $smtp = bless( {}, 'Local::SMTP' );
            ok( $protected->smtpsend( Host => $smtp ), "$method submits to SMTP" ) or next;
            unlike( $smtp->{data}, qr/^Bcc:.*(?:hidden|second)\@example\.test/mi, "$method does not expose envelope Bcc in DATA" );
            is_deeply( $smtp->{to}, [ qw( alice@example.test hidden@example.test second@example.test ) ], "$method retains both blind recipients" );
            my $unprotected = $smtp->{data};
            if( $method ne 'smime_sign' )
            {
                my $decryptor = Crypt::SMIME->new;
                $decryptor->setPrivateKey( $key_pem, $cert_pem );
                $unprotected = eval{ $decryptor->decrypt( $unprotected ) };
                ok( defined( $unprotected ) && length( $unprotected ), "$method decrypts successfully" ) or next;
                unlike( $unprotected, qr/(?:hidden|second)\@example\.test/i, "$method has no Bcc addresses inside protected payload" );
            }
            if( $method ne 'smime_encrypt' )
            {
                my $verifier = Crypt::SMIME->new;
                $verifier->setPublicKey( $cert_pem );
                my $checked = eval{ $verifier->check( $unprotected ) };
                my $error = $@;
                ok( defined( $checked ) && length( $checked ), "$method signature verifies" ) or diag( $error );
            }
        }
    }
};

done_testing;

__END__
