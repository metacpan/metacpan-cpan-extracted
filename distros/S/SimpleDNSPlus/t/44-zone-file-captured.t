use 5.014;
use warnings;

use Carp           qw(croak);
use File::Basename qw(dirname);
use JSON::PP       qw(decode_json);
use MIME::Base64   qw(decode_base64);
use Test::More;

use SimpleDNSPlus::ZoneFile;

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

# Every zone file the seven server versions returned while the fixtures were captured has to be
# read, and has to come out of the writer as a file that reads the same. Where a server gave
# the same zone as a zone file and as the records of the v2 API, the two have to agree.

my @servers = sort grep { -d } glob 't/fixtures/capture/*';
ok(scalar(@servers), 'the captured fixtures are here');

my %seen_layout;
for my $server (@servers) {
  my @reads = zone_reads($server);
  next if !@reads;

  subtest "$server: zone files" => sub {
    check_zone_file($_) for grep { $_->{kind} eq 'file' } @reads;
  };

  my @pairs = same_zone_both_ways(@reads);
  next if !@pairs;
  subtest "$server: zone files against the records of the v2 API" => sub {
    check_pair(@{$_}) for @pairs;
  };
}

ok($seen_layout{old}, 'files in the layout of 5.x were read');
ok($seen_layout{new}, 'files in the layout of 6.0 and later were read');

is_deeply(\@warnings, [], 'nothing warned');

done_testing;

sub check_zone_file {
  my ($read) = @_;
  my $zone_file =
    eval { SimpleDNSPlus::ZoneFile->parse(zone => $read->{zone}, text => $read->{body}) };
  ok($zone_file, "$read->{where} is read") or return diag($@);
  $seen_layout{ $read->{body} =~ /IN SOA\t[(]/ ? 'new' : 'old' }++ if $zone_file->soa;

  # What a secondary zone gives before its first transfer: nothing to write.
  return if !$zone_file->records;

  my $again =
    eval { SimpleDNSPlus::ZoneFile->parse(zone => $read->{zone}, text => $zone_file->as_string); };
  ok($again, "$read->{where} is read again after writing it") or return diag($@);
  is_deeply(
    [sort map { fields($_) } $again->records],
    [sort map { fields($_) } $zone_file->records],
    "$read->{where} has the same records after writing it"
  );
  return;
}

sub check_pair {
  my ($file, $list) = @_;
  my $zone_file = SimpleDNSPlus::ZoneFile->parse(zone => $file->{zone}, text => $file->{body});
  my @expected  = map {
    join q{ | }, $_->{Name}, $_->{Type}, $_->{TTL}, $_->{Data}, file_comment($_) // '(no comment)'
  } @{ decode_json($list->{body}) };
  is_deeply([map { fields($_) } $zone_file->records],
    \@expected, "$file->{where} gives what $list->{where} gives");
  return;
}

# The comment a record has in the zone file the server writes. The SOA never has one there:
# 9.1 keeps a comment for it (the one that followed its last number in the file it was sent)
# and gives it in the record list, but writes its own fixed notes in the zone file instead.
sub file_comment {
  my ($listed) = @_;
  return $listed->{Type} eq 'SOA' ? undef : $listed->{Comment};
}

sub fields {
  my ($record) = @_;
  return join q{ | }, $record->name, $record->type, $record->ttl, $record->data,
    $record->comment // '(no comment)';
}

# The answers of a server that hold a zone: as a zone file, or as the record list of v2.
# Each carries a count of the requests that came between reads, so that two reads with the
# same count are known to show the zone in the same state.
sub zone_reads {
  my ($server) = @_;
  my (@reads, $changes);
  for my $file (sort glob "$server/*.json") {
    my $group = eval { decode_json(slurp($file)) } // next;
    my $index = 0;
    for my $exchange (@{ ref $group eq 'HASH' && $group->{exchanges} || [] }) {
      $index++;
      my $read = zone_read($exchange, dirname($file));
      $changes++ if !$read;
      next       if !$read || !length $read->{body};
      push @reads, { %{$read}, state => $changes // 0, where => "$file #$index" };
    }
  }
  return @reads;
}

sub zone_read {
  my ($exchange, $directory) = @_;
  my ($request,  $response)  = @{$exchange}{qw(request response)};
  return if $request->{method} ne 'GET' || ($response->{status} // 0) != 200;
  my ($path, $query) = split /[?]/, $request->{target}, 2;
  my ($zone, $kind) =
      $path =~ m{\A/getzone(?:version)?\z}i    ? (($query // q{}) =~ /(?:\A|&)zone=([^&]*)/, 'file')
    : $path =~ m{/zones/([^/]+)/masterfile\z}i ? ($1, 'file')
    : $path =~ m{/zones/([^/]+)/records\z}i    ? ($1, 'list')
    :                                            return;
  my $version = ($query // q{}) =~ /(?:\A|&)(?:serial|version)=([^&]*)/ ? $1 : 'current';
  $zone = lc($zone =~ s/[+]/ /gr =~ s/%([[:xdigit:]]{2})/chr hex $1/egr) =~ s/[.]\z//r;
  return { kind => $kind, zone => $zone, version => $version, body => body($response, $directory) };
}

sub body {
  my ($response, $directory) = @_;
  return $response->{body}                          if defined $response->{body};
  return slurp("$directory/$response->{body_file}") if defined $response->{body_file};
  return decode_base64($response->{body_base64} // q{});
}

# A zone file and a record list of the same zone and version with no other request between.
sub same_zone_both_ways {
  my (@reads) = @_;
  my (%file, @pairs);
  for my $read (@reads) {
    my $key = join q{ }, @{$read}{qw(zone version state)};
    $file{$key} //= $read if $read->{kind} eq 'file';
  }
  for my $list (grep { $_->{kind} eq 'list' } @reads) {
    my $file = $file{ join q{ }, @{$list}{qw(zone version state)} } // next;
    push @pairs, [$file, $list];
  }
  return @pairs;
}

sub slurp {
  my ($file) = @_;
  open my $in, '<:raw', $file or croak "Cannot read $file: $!";
  my $content = do { local $/ = undef; <$in> };
  close $in or croak "Cannot close $file: $!";
  return $content;
}
