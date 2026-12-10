#!perl
use 5.20.0;
use strict;
use warnings FATAL => 'all';
use lib 't';
use Mail::TLSRPT::Pragmas;
use Test::More;
use Test::Exception;
use Time::HiRes qw{time};
use Mail::TLSRPT;
use Mail::TLSRPT::Record;

sub record($mailto_addresses,$https_urls,$ignored=[]) {
  return { domain => 'example.net', mailto_addresses => $mailto_addresses, https_urls => $https_urls, ignored => $ignored };
}

sub error($type,$description) {
  return { type => $type, description => $description };
}

# Each test is a name, the TXT records as lists of strings, and the record or
# error wanted
my @tests = (
  [ 'strings joined without a space', [ [ 'v=TLSRPTv1; rua=mailto:tls@exa', 'mple.com' ] ],
    record( [ 'tls@example.com' ], [] ) ],
  [ 'mailto and https with a trailing delimiter', [ [ 'v=TLSRPTv1;rua=mailto:a@x.example , https://r.example.net/x;' ] ],
    record( [ 'a@x.example' ], [ 'https://r.example.net/x' ] ) ],
  [ 'space after the delimiter', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example' ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'trailing space', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example ' ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'malformed extension', [ [ 'v=TLSRPTv1 ; rua=mailto:a@x.example; ext=a b' ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'another TXT record', [ [ 'v=spf1 -all' ], [ 'v=TLSRPTv1; rua=mailto:a@x.example' ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'mailto percent-encoded with header fields', [ [ 'v=TLSRPTv1; rua=MAILTO:a%2Bb@x.example?subject=hi' ] ],
    record( [ 'a+b@x.example' ], [] ) ],
  [ 'mailto with two addresses', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example%2Cb@y.example' ] ],
    record( [ 'a@x.example', 'b@y.example' ], [] ) ],
  [ 'first rua', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example; rua=mailto:b@y.example' ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'an entry ignored', [ [ 'v=TLSRPTv1; rua=mailto:0, https://r.example/' ] ],
    record( [], [ 'https://r.example/' ], [ q{'mailto:0' is not a mailto: URI with email addresses} ] ) ],
  [ 'no records', [],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'only SPF', [ [ 'v=spf1 -all' ] ],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'upper case v', [ [ 'V=TLSRPTv1;rua=mailto:a@x.example' ] ],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'version 10', [ [ 'v=TLSRPTv10;rua=mailto:a@x.example' ] ],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'bare version', [ [ 'v=TLSRPTv1' ] ],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'leading space', [ [ ' v=TLSRPTv1;rua=mailto:a@x.example' ] ],
    error( 'no-record', '_smtp._tls.example.net has no TXT record beginning v=TLSRPTv1;' ) ],
  [ 'two records', [ [ 'v=TLSRPTv1;rua=mailto:a@x.example' ], [ 'v=TLSRPTv1 ;rua=mailto:b@y.example' ] ],
    error( 'multiple-records', q{_smtp._tls.example.net has 2 TXT records beginning v=TLSRPTv1;: 'v=TLSRPTv1;rua=mailto:a@x.example', 'v=TLSRPTv1 ;rua=mailto:b@y.example'} ) ],
  [ 'no fields', [ [ 'v=TLSRPTv1;' ] ],
    error( 'no-rua', q{_smtp._tls.example.net has no rua in 'v=TLSRPTv1;'} ) ],
  [ 'upper case rua', [ [ 'v=TLSRPTv1; RUA=mailto:a@x.example' ] ],
    error( 'no-rua', q{_smtp._tls.example.net has no rua in 'v=TLSRPTv1; RUA=mailto:a@x.example'} ) ],
  [ 'no destinations', [ [ 'v=TLSRPTv1; rua=mailto:0' ] ],
    error( 'no-destinations', q{_smtp._tls.example.net has no rua a report can be sent to; 'mailto:0' is not a mailto: URI with email addresses} ) ],
  [ 'none of several destinations', [ [ "v=TLSRPTv1; rua=mailto:\x80\@x.example,http://h.example/,ftp:x" ] ],
    error( 'no-destinations', q{_smtp._tls.example.net has no rua a report can be sent to; 'mailto:\x80@x.example' is not a mailto: URI with email addresses; 'http://h.example/' is not a mailto: or https: URI; 'ftp:x' is not a mailto: or https: URI} ) ],
);

# Entries that can't be used, given alongside one that can
my %ignored = (
  'mailto:' => 'is not a mailto: URI with email addresses',
  'mailto:?to=a@x.example' => 'is not a mailto: URI with email addresses',
  'mailto:a@localhost' => 'is not a mailto: URI with email addresses',
  'mailto:a@x.example!10m' => 'is not a mailto: URI with email addresses',
  'mailto:a@-x.example' => 'is not a mailto: URI with email addresses',
  'mailto:a@x.example%2C' => 'is not a mailto: URI with email addresses',
  'https://x-.example/' => 'is not an https: URL with a domain name',
  'https://u@h.example/' => 'is not an https: URL with a domain name',
  'https://localhost/' => 'is not an https: URL with a domain name',
  'https://127.0.0.1/' => 'is not an https: URL with a domain name',
  'https://0x7f.1/' => 'is not an https: URL with a domain name',
  'https://127.0x1/' => 'is not an https: URL with a domain name',
  'https://0x7f.0x1/' => 'is not an https: URL with a domain name',
  "https://r.example/\x{212A}" => 'is not an https: URL with a domain name',
  "http\x{17F}://r.example/" => 'is not a mailto: or https: URI',
  'https://r.example/x y' => 'is not an https: URL with a domain name',
  "https://r.example/x\r\nX-Evil: 1" => 'is not an https: URL with a domain name',
  'https://r.example/' . ( 'x' x 2048 ) => 'is not an https: URL with a domain name',
  'mailto:a@192.0.2.1' => 'is not a mailto: URI with email addresses',
  'mailto:a@x.example%0D%0ABcc:y@z.example' => 'is not a mailto: URI with email addresses',
  'mailto:%22a%0D%0ABcc:%20y%22@x.example' => 'is not a mailto: URI with email addresses',
  "mailto:a\@x.example\r\nBcc: y\@z.example" => 'is not a mailto: URI with email addresses',
  'mailto:' . ( 'a' x 65 ) . '@x.example' => 'is not a mailto: URI with email addresses',
  'http://h.example/' => 'is not a mailto: or https: URI',
  'ftp:x' => 'is not a mailto: or https: URI',
);
foreach my $entry ( sort keys %ignored ) {
  my $printable = $entry =~ s/([^\x20-\x7e])/sprintf( '\x%02X', ord $1 )/ger;
  push @tests, [ 'ignored ' . substr( $printable, 0, 60 ), [ [ "v=TLSRPTv1; rua=$entry,https://r.example/" ] ],
    record( [], [ 'https://r.example/' ], [ "'$printable' $ignored{$entry}" ] ) ];
}

push @tests,
  [ 'only the first 3 mailto addresses and 2 https URLs', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example%2Cb@x.example, https://1.example/, mailto:c@x.example%2Cd@x.example, https://2.example/, https://3.example/' ] ],
    record( [ 'a@x.example', 'b@x.example', 'c@x.example' ], [ 'https://1.example/', 'https://2.example/' ],
      [ q{'d@x.example' is after the first 3 mailto: addresses}, q{'https://3.example/' is after the first 2 https: URLs} ] ) ],
  [ 'a record of 4096 characters', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example; x=' . ( 'y' x 4058 ) ] ],
    record( [ 'a@x.example' ], [] ) ],
  [ 'a record of 4097 characters', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example; x=' . ( 'y' x 4059 ) ] ],
    error( 'too-long', '_smtp._tls.example.net has a TXT record of 4097 characters, over 4096' ) ];

subtest 'records' => sub {
  foreach my $test ( @tests ) {
    my ( $name, $records, $wanted ) = $test->@*;
    my ( $record, $error ) = Mail::TLSRPT::Record->parse_txt( 'example.net', $records );
    if ( exists $wanted->{type} ) {
      is( $record, undef, "$name: no record" );
      is_deeply( $error, $wanted, "$name: error" );
    }
    else {
      is( $error, undef, "$name: no error" );
      is_deeply( { map { $_ => $record->$_ } qw{ domain mailto_addresses https_urls ignored } }, $wanted, "$name: record" );
    }
  }
};

subtest 'domain' => sub {
  my ($record) = Mail::TLSRPT::Record->parse_txt( 'Example.NET', [ [ 'v=TLSRPTv1; rua=mailto:a@x.example' ] ] );
  is( $record->domain, 'example.net', 'domain is lowercased' );
  my %bad = (
    "b\x{fc}cher.example" => 'b\xFCcher.example',
    'example.net.' => 'example.net.',
    'localhost' => 'localhost',
    '-x.example' => '-x.example',
    "x.example\r\nBcc: y\@z.example" => 'x.example\x0D\x0ABcc: y@z.example',
    '192.0.2.1' => '192.0.2.1',
  );
  foreach my $domain ( sort keys %bad ) {
    throws_ok( sub { Mail::TLSRPT::Record->parse_txt( $domain, [] ) }, qr/^domain: "\Q$bad{$domain}\E" is not an A-label domain name/, "$bad{$domain} dies" );
  }
};

subtest 'a record padded with spaces' => sub {
  # Trying a run of spaces from each of its characters takes seconds
  my $started = time;
  my ($record) = Mail::TLSRPT::Record->parse_txt( 'example.net', [ [ 'v=TLSRPTv1;rua=mailto:a@x.example , ' . ( ' ' x 4000 ) . ',;x=y' ] ] );
  is_deeply( $record->mailto_addresses, [ 'a@x.example' ], 'is read' );
  cmp_ok( time - $started, '<', 0.5, 'at once' );
};

subtest 'new' => sub {
  # These go into a report's email headers or POST, however the record was
  # made
  my %bad = (
    domain => "x.example\r\nBcc: y\@z.example",
    mailto_addresses => [ "a\@x.example\r\nBcc: y\@z.example" ],
    https_urls => [ "https://r.example/\r\nX-Evil: 1" ],
  );
  foreach my $attribute ( sort keys %bad ) {
    dies_ok( sub { Mail::TLSRPT::Record->new( domain => 'example.net', $attribute => $bad{$attribute} ) }, "a CRLF in $attribute dies" );
  }
  dies_ok( sub { Mail::TLSRPT::Record->new( domain => '192.0.2.1' ) }, 'an IP address as the domain dies' );
  lives_ok( sub { Mail::TLSRPT::Record->new( domain => 'example.net', mailto_addresses => [ 'a@x.example' ], https_urls => [ 'https://r.example/' ] ) }, 'a good record lives' );
};

done_testing;
