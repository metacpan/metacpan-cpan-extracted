use 5.014;
use warnings;

use lib 't/lib';

use Local::Canned;
use Scalar::Util qw(blessed);
use Test::More;

# SimpleDNSPlus::Compatibility is written by hand, for people. Its tables say what the code
# does, so they are read here and held against the code: a page that promises what a version
# cannot do is worse than no page.

my $PAGE     = 'lib/SimpleDNSPlus/Compatibility.pod';
my @VERSIONS = qw(5.0 5.1 5.2 5.3 6.0 8.0 9.1);
my $ZONE     = 'example.com';
my %ADDRESS  = (Name => "www.$ZONE", Type => 'A', Data => '192.0.2.1');

# One call for each line of the table of arguments, which asks for what the line names.
my %ASKS_FOR = (
  'A zone that is suspended (create_zone, update_zone)' =>
    sub { $_[0]->create_zone($ZONE, Suspended => 1) },
  'The default TTL of a zone (create_zone, update_zone)' =>
    sub { $_[0]->create_zone($ZONE, DefaultTTL => 3600) },
  'The zones of an account (zones)'                 => sub { $_[0]->zones(account => 'someone') },
  'A stored version of a zone (records, zone_file)' =>
    sub { $_[0]->records($ZONE, version => 2_026_010_101) },
  'A comment on one record (add_record and the like)' =>
    sub { $_[0]->add_record($ZONE, %ADDRESS, Comment => 'the web server') },
  'A comment on the addresses of a host (update_host)' =>
    sub { $_[0]->update_host("www.$ZONE", '192.0.2.1', comment => 'the web server') },
  'A comment with characters outside ASCII' =>
    sub { $_[0]->update_host("www.$ZONE", '192.0.2.1', comment => "se\x{F1}al") },
);

sub section {
  my ($title) = @_;
  open my $in, '<:encoding(UTF-8)', $PAGE or die "Cannot read $PAGE: $!\n";
  my $text = do { local $/ = undef; <$in> };
  close $in or die "Cannot close $PAGE: $!\n";
  my ($section) = $text =~ /^=head1 \Q$title\E\n(.*?)(?=^=head1 )/ms;
  return $section;
}

# The lines of a table: { $label => { $version => 1 or 0 } }, and the versions of its heading.
sub table {
  my ($title) = @_;
  my $cell = qr/(?:yes|-)/;
  my (%rows, @heading);
  for my $line (split /\n/, section($title) // q{}) {
    if (!@heading && $line =~ /\A  \S.*?\s((?:\d[.]\d\s*){2,})\z/) {
      @heading = split q{ }, $1;
      next;
    }
    my ($label, $cells) = $line =~ /\A  (\S.*?)\s+($cell(?:\s+$cell)+)\z/ or next;
    my @cells = split q{ }, $cells;
    die "The line of '$label' has ", scalar @cells, " cells\n" if @cells != @heading;
    die "'$label' is there twice\n" if $rows{$label};
    $rows{$label} = { map { $heading[$_] => $cells[$_] eq 'yes' ? 1 : 0 } 0 .. $#heading };
  }
  return (\%rows, \@heading);
}

# A client for a version of the server that never gets an answer, with the list of what it
# tried to send.
sub client {
  my (%arguments) = @_;
  return Local::Canned->client(['the test has no server'], %arguments);
}

# Whether a version takes what is asked of it: refused as unsupported with nothing sent, or
# sent, which is as far as it gets here.
sub is_taken {
  my ($version, $asks) = @_;
  my ($dns,     $sent) = client(server_version => $version);
  my $error          = eval { $asks->($dns); 1 } ? undef : $@;
  my $is_unsupported = blessed $error && $error->isa('SimpleDNSPlus::Error::Unsupported');
  return 'refused after something was sent'  if $is_unsupported && @{$sent};
  return 0                                   if $is_unsupported;
  return 'not refused, and nothing was sent' if !@{$sent};
  return 1;
}

subtest 'the operations of each version' => sub {
  my ($rows, $heading) = table('OPERATIONS BY VERSION');
  is_deeply($heading, \@VERSIONS, 'the table has a column for each version');
  is_deeply(
    [sort keys %{$rows}],
    [SimpleDNSPlus::Operations->names],
    'and a line for each operation, and for nothing else'
  );

  for my $version (@VERSIONS) {
    my ($dns)     = client(server_version => $version);
    my %supported = map { $_ => $dns->supports($_) } keys %{$rows};
    my %promised  = map { $_ => $rows->{$_}{$version} } keys %{$rows};
    is_deeply(\%promised, \%supported, "$version has what its column says");
  }

  my ($first_api) = client(server_version => '8.0', api => 'v1');
  my %supported   = map { $_ => $first_api->supports($_) } keys %{$rows};
  my %promised    = map { $_ => $rows->{$_}{'6.0'} } keys %{$rows};
  is_deeply(\%supported, \%promised, 'an 8.0 asked through the API v. 1 has what 6.0 has');
};

subtest 'the arguments of each version' => sub {
  my ($rows, $heading) = table('ARGUMENTS BY VERSION');
  is_deeply($heading,             \@VERSIONS,            'the table has a column for each version');
  is_deeply([sort keys %{$rows}], [sort keys %ASKS_FOR], 'and every line of it is tried here');

  for my $label (sort keys %ASKS_FOR) {
    my %taken = map { $_ => is_taken($_, $ASKS_FOR{$label}) } @VERSIONS;
    is_deeply(\%taken, $rows->{$label}, $label);
  }
};

subtest 'how the server is reached' => sub {
  my ($rows, $heading) = table('HOW THE SERVER IS REACHED');
  is_deeply($heading, \@VERSIONS, 'the table has a column for each version');
  is(scalar keys %{$rows}, 5, 'and its five lines are read');
  is_deeply(
    $rows->{'Basic authentication'},
    { map { $_ => 1 } @VERSIONS },
    'every version has Basic authentication'
  );
};

done_testing;
