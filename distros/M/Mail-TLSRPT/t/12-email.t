#!perl
use 5.20.0;
use strict;
use warnings FATAL => 'all';
use lib 't';
use Mail::TLSRPT::Pragmas;
use Test::More;
use Test::Exception;
use Mail::TLSRPT;
use Mail::TLSRPT::Report;
use Mail::TLSRPT::Policy;
use Mail::TLSRPT::Record;
use MIME::Base64 qw{ decode_base64 };
use DateTime;
use IO::Uncompress::Gunzip qw{ gunzip };

my %report_args = (
  organization_name => 'Fastmail',
  start_datetime => 1764547200,
  end_datetime => 1764633600,
  contact_info => 'tlsrpt@fastmail.example',
  report_id => '9f86d081884c7d65',
  policies => [ Mail::TLSRPT::Policy->new(
    policy_type => 'sts',
    policy_string => [ 'version: STSv1', 'mode: enforce' ],
    policy_domain => 'example.net',
    policy_mx_hosts => [ 'mx.example.net' ],
    total_successful_session_count => 10,
    total_failure_session_count => 0,
  ) ],
);
my $report = Mail::TLSRPT::Report->new(%report_args);
my ($record) = Mail::TLSRPT::Record->parse_txt( 'example.net', [ [ 'v=TLSRPTv1; rua=mailto:a@example.net,mailto:b@example.net' ] ] );

my $wanted = join( "\r\n",
  'From: tlsrpt@fastmail.example',
  'To: a@example.net,',
  ' b@example.net',
  'Date: DATE',
  'Message-ID: <9f86d081884c7d65@fastmail.example>',
  'Subject: Report Domain: example.net',
  ' Submitter: fastmail.example',
  ' Report-ID: <9f86d081884c7d65@fastmail.example>',
  'TLS-Report-Domain: example.net',
  'TLS-Report-Submitter: fastmail.example',
  'Auto-Submitted: auto-generated',
  'TLS-Required: No',
  'MIME-Version: 1.0',
  'Content-Type: multipart/report; report-type="tlsrpt";',
  ' boundary="=_tlsrpt"',
  '',
  '--=_tlsrpt',
  'Content-Type: text/plain; charset=us-ascii',
  '',
  'This is an aggregate TLS report from fastmail.example',
  '',
  '--=_tlsrpt',
  'Content-Type: application/tlsrpt+gzip',
  'Content-Transfer-Encoding: base64',
  'Content-Disposition: attachment;',
  ' filename="fastmail.example!example.net!1764547200!1764633600.json.gz"',
  '',
  'BASE64--=_tlsrpt--',
  '',
);

subtest 'as_email' => sub {
  my $email = $report->as_email($record);
  my $rfc5322_date = qr/\A(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), \d\d (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4} \d\d:\d\d:\d\d \+0000\z/;
  my ($date) = $email =~ /^Date: ([^\r]*)\r$/m;
  like( $date, $rfc5322_date, 'Date is in RFC 5322 form, in UTC' );
  my $default_locale = DateTime->DefaultLocale;
  DateTime->DefaultLocale('de');
  my ($de_date) = $report->as_email($record) =~ /^Date: ([^\r]*)\r$/m;
  DateTime->DefaultLocale( $default_locale->code );
  like( $de_date, $rfc5322_date, 'Date is in RFC 5322 form with another DateTime default locale' );
  my ($base64) = $email =~ /\r\n\r\n([A-Za-z0-9+\/=\r\n]+\r\n)--=_tlsrpt--/;
  my $masked = $email =~ s/^Date: [^\r]*/Date: DATE/mr =~ s/\Q$base64\E/BASE64/r;
  is( $masked, $wanted, 'email is as expected' );
  gunzip( \decode_base64($base64), \my $json ) or die;
  is( $json, $report->as_json, 'attachment is the report' );
  unlike( $email, qr/(?<!\r)\n|\r(?!\n)/, 'every line ends in CRLF' );
  ok( ! grep( { length > 998 } split( /\r\n/, $email ) ), 'every line is under 998 bytes' );
};

subtest 'long report domain' => sub {
  my $label = 'a' x 40;
  my ($long_record) = Mail::TLSRPT::Record->parse_txt( "$label.example", [ [ 'v=TLSRPTv1; rua=mailto:a@example.net' ] ] );
  like( $report->as_email($long_record), qr/\r\n filename="fastmail\.example!$label\.example!1764547200!1764633600\.json\.gz"\r\n/, 'filename is whole' );
};

subtest 'errors' => sub {
  my %no_contact_info = %report_args;
  delete $no_contact_info{contact_info};
  throws_ok( sub { Mail::TLSRPT::Report->new(%no_contact_info)->as_email($record) }, qr/^contact-info: as_email needs an email address/, 'no contact-info dies' );
  foreach my $contact_info ( 'https://r.example/', 'mailto:a@b.example', 'a@-b.example' ) {
    throws_ok( sub { Mail::TLSRPT::Report->new( %report_args, contact_info => $contact_info )->as_email($record) }, qr/^contact-info: as_email needs an email address/, "contact-info $contact_info dies" );
  }
  throws_ok( sub { Mail::TLSRPT::Report->new( %report_args, report_id => '2020-03-02T00:00:00Z_x.example' )->as_email($record) }, qr/^report-id: "2020-03-02T00:00:00Z_x\.example" is not dot-atom text/, 'report-id that is not dot-atom text dies' );
};

done_testing;
