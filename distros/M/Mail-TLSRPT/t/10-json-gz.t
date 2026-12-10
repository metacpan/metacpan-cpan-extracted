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
use IO::Uncompress::Gunzip qw{ gunzip };

sub read_file($file_name) {
  open my $fh, '<', $file_name;
  my @lines = <$fh>;
  close $fh;
  return join('',@lines);
}

my $report = Mail::TLSRPT::Report->new_from_json( read_file('t/data/report.json') );

subtest 'as_json_gz' => sub {
  my $gzipped = $report->as_json_gz;
  is( substr( $gzipped, 0, 8 ), "\x1f\x8b\x08\0\0\0\0\0", 'gzip header has no name or time' );
  gunzip( \$gzipped, \my $json ) or die;
  is( $json, $report->as_json, 'gunzips to as_json' );
  is( $report->as_json_gz, $gzipped, 'the same report gives the same bytes' );
  my $read;
  lives_ok( sub { $read = Mail::TLSRPT::Report->new_from_json($gzipped) }, 'new_from_json reads it' );
  is( $read->as_json, $report->as_json, 'and gives the same report' );
};

done_testing;
