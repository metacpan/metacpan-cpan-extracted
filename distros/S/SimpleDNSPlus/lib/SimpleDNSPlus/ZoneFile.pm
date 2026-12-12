package SimpleDNSPlus::ZoneFile;

use 5.014;
use strict;
use warnings;

use Scalar::Util qw(blessed);
use SimpleDNSPlus::Error::Invalid;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Record;
use SimpleDNSPlus::ZoneFile::Lexer;

our $VERSION = '4.00';

# A zone file can be used where its text is wanted. One with no records is the empty text,
# and is still something: what a server gives for a zone it has no records of.
use overload
  q{""}    => sub { return $_[0]->text },
  bool     => sub { return 1 },
  fallback => 1;

my $MAX_TTL = 2**31 - 1;

my %SECONDS_IN = (s => 1, m => 60, h => 3600, d => 86_400, w => 604_800);

my %DIRECTIVE = ('$TTL' => \&_set_default_ttl, '$ORIGIN' => \&_set_origin);

# Where the data of a record type holds a domain name, counted from 0. A name there is
# relative to the origin like the name of the record, so it has to be completed. The data of
# other types is kept as written.
my %NAME_FIELDS = (
  (map { $_ => [0] } qw(CNAME DNAME MB MD MF MG MR NS NSAP-PTR NSEC NXT PTR)),
  (map { $_ => [1] } qw(AFSDB HTTPS KX LP MX RT SVCB)),
  (map { $_ => [0, 1] } qw(MINFO RP SOA TALINK)),
  A6    => [2],
  NAPTR => [5],
  PX    => [1, 2],
  RRSIG => [7],
  SIG   => [7],
  SRV   => [3],
);

my $CLASS = qr/(?:IN|CH|CS|HS|CLASS\d+)/i;

my $SOA_FIELDS       = 7;
my @SOA_TIME_FIELDS  = (3 .. 6);
my $SOA_SERIAL_FIELD = 2;

sub new {
  my ($class, %args) = @_;
  _refuse_unknown(\%args, qw(zone default_ttl records));
  my $self = bless { zone => _zone($args{zone}), records => [] }, $class;
  $self->{default_ttl} = _default_ttl($args{default_ttl});
  my $records = $args{records} // [];
  _refuse('records', 'The records are given as a reference to a list') if ref $records ne 'ARRAY';
  $self->add_record($_) for @{$records};
  return $self;
}

sub parse {
  my ($class, %args) = @_;
  _refuse_unknown(\%args, qw(zone text));
  _refuse('text', 'The text of the zone file is needed') if !defined $args{text};
  my $self = $class->new(zone => $args{zone});

  # An editor on Windows may have put a byte order mark at the start of the file.
  my $text    = $args{text} =~ s/\A(?:\x{FEFF}|\xEF\xBB\xBF)//r;
  my $context = { origin => $self->{zone} };
  for my $entry (SimpleDNSPlus::ZoneFile::Lexer::entries($text)) {
    my $is_directive = !$entry->{indented} && $entry->{tokens}[0] =~ /\A[\$]/;
    if ($is_directive) { $self->_apply_directive($context, $entry) }
    else               { $self->_read_record($context, $entry) }
  }
  $self->{text} = $args{text};
  return $self;
}

sub zone        { return $_[0]{zone} }
sub default_ttl { return $_[0]{default_ttl} }
sub soa         { return $_[0]{soa} }

sub records {
  my ($self) = @_;
  return @{ $self->{records} };
}

sub add_record {
  my ($self, @fields) = @_;
  my $record = @fields == 1 ? $fields[0] : SimpleDNSPlus::Record->new(@fields);
  _refuse('record', 'A record of a zone file is a SimpleDNSPlus::Record')
    if !blessed $record || !$record->isa('SimpleDNSPlus::Record');
  _refuse('name', q{'} . $record->name . "' is not a name of the zone $self->{zone}")
    if !defined $self->_name_in_zone($record->name);
  my $problem = $self->_soa_problem($record);
  _refuse('data', $problem) if defined $problem;

  # The text that was read is no longer the text of this zone file.
  delete $self->{text};
  return $self->_keep($record);
}

sub text {
  my ($self) = @_;
  return $self->{text} if defined $self->{text};
  return @{ $self->{records} } ? $self->as_string : q{};
}

sub as_string {
  my ($self) = @_;
  my $soa = $self->{soa};
  _refuse('records', 'A zone file needs an SOA record') if !$soa;

  # The default TTL that was given, or else the TTL of the SOA, or else its last number.
  my $minimum       = (split q{ }, $soa->data)[-1];
  my ($default_ttl) = grep { defined } $self->{default_ttl}, $soa->ttl, $minimum;
  my @others        = grep { $_ != $soa } @{ $self->{records} };
  my @lines =
    ("\$TTL $default_ttl", map { $self->_record_line($_, $default_ttl) } $soa, @others);
  return join q{}, map { "$_\r\n" } @lines;
}

sub _refuse {
  my ($argument, $message) = @_;
  return SimpleDNSPlus::Error::Invalid->throw(message => $message, argument => $argument);
}

sub _refuse_unknown {
  my ($args, @known) = @_;
  my %is_known = map { $_ => 1 } @known;
  for my $name (sort keys %{$args}) {
    _refuse($name, "Unknown argument '$name'") if !$is_known{$name};
  }
  return;
}

sub _parse_error {
  my ($entry, $problem) = @_;
  return SimpleDNSPlus::Error::Parse->throw(
    message     => "Zone file line $entry->{line_number}: $problem",
    line_number => $entry->{line_number},
  );
}

sub _zone {
  my ($zone) = @_;
  _refuse('zone', 'The name of the zone is needed') if !defined $zone || !length $zone;
  _refuse('zone', "A zone name cannot have spaces or line breaks: '$zone'") if $zone =~ /\s/;
  return $zone eq q{.} ? $zone : $zone =~ s/[.]\z//r;
}

sub _default_ttl {
  my ($ttl) = @_;
  return if !defined $ttl;
  _refuse('default_ttl', "A TTL is a whole number of seconds from 0 to $MAX_TTL, not '$ttl'")
    if $ttl !~ /\A\d+\z/ || $ttl > $MAX_TTL;
  return $ttl + 0;
}

sub _keep {
  my ($self, $record) = @_;
  push @{ $self->{records} }, $record;
  $self->{soa} = $record if $record->type eq 'SOA';
  return $record;
}

# What is wrong with an SOA record for this zone, if anything. The writer lays the SOA out by
# its fields and takes the default TTL from the last one, so its shape is checked here.
sub _soa_problem {
  my ($self, $record) = @_;
  return if $record->type ne 'SOA';

  return 'A zone file has only one SOA record' if $self->{soa};
  return q{The SOA record is for '} . $record->name . "', not for the zone $self->{zone}"
    if lc $record->name ne lc $self->{zone};
  my @fields = split q{ }, $record->data;
  return 'An SOA record has two names and five numbers'
    if @fields != $SOA_FIELDS || grep { !/\A\d+\z/ } @fields[$SOA_SERIAL_FIELD .. $#fields];
  return;
}

# The part of a name before the zone name: '@' for the zone itself, and undef for a name that
# is not in the zone.
sub _name_in_zone {
  my ($self, $name) = @_;
  my $zone = $self->{zone};
  return q{@}  if lc $name eq lc $zone;
  return $name if $zone eq q{.};
  my $cut = length($name) - length($zone) - 1;
  return if $cut < 1 || lc substr($name, $cut) ne lc ".$zone";
  return substr $name, 0, $cut;
}

# --- Reading -------------------------------------------------------------------------------

sub _apply_directive {
  my ($self, $context, $entry) = @_;
  my ($name, @values) = @{ $entry->{tokens} };
  my $handler = $DIRECTIVE{ uc $name };
  _parse_error($entry, "the directive $name is not supported") if !$handler;
  _parse_error($entry, "$name takes one value")                if @values != 1;
  return $self->$handler($context, $entry, $values[0]);
}

sub _set_default_ttl {
  my ($self, $context, $entry, $value) = @_;
  my $ttl = _seconds_or_fail($entry, $value, 'a TTL');
  $context->{default_ttl} = $ttl;
  $self->{default_ttl}    = $ttl if !defined $self->{default_ttl};
  return;
}

sub _set_origin {
  my ($self, $context, $entry, $value) = @_;
  my $origin = _full_name($value, $context->{origin});
  _parse_error($entry, "$value cannot be an origin") if !defined $origin;
  $context->{origin} = $origin;
  return;
}

sub _read_record {
  my ($self, $context, $entry) = @_;
  my @tokens = @{ $entry->{tokens} };
  my $name = $entry->{indented} ? $context->{name} : _full_name(shift @tokens, $context->{origin});
  _parse_error($entry,
    $entry->{indented}
    ? 'there is no record before this one to take the name from'
    : 'a record name cannot have quotes')
    if !defined $name;
  $context->{name} = $name;

  my ($ttl, $type) = _ttl_and_type($entry, \@tokens);
  _parse_error($entry, "the $type record has no data") if !@tokens;
  my @data = _complete_names($type, $context->{origin}, @tokens);
  @data = _soa_in_seconds($entry, @data) if $type eq 'SOA';
  $ttl //= $context->{default_ttl} // $context->{last_ttl};

  # A file with no $TTL gives its records the TTL of the one before, and the first of them,
  # the SOA, its own minimum field. That is what BIND does with such a file.
  $ttl = $data[-1] if $type eq 'SOA' && !defined $ttl;
  $context->{last_ttl} = $ttl;

  my $record = SimpleDNSPlus::Record->new(
    name    => $name,
    type    => $type,
    ttl     => $ttl,
    data    => "@data",
    comment => $entry->{comment},
  );
  my $problem = $self->_soa_problem($record);
  _parse_error($entry, lcfirst $problem) if defined $problem;
  return $self->_keep($record);
}

# The TTL and the class come before the type, in either order, and both may be missing.
sub _ttl_and_type {
  my ($entry, $tokens) = @_;
  my ($ttl, $has_class);
  while (defined(my $token = shift @{$tokens})) {
    if ($token =~ /\A\d/ && !defined $ttl) {
      $ttl = _seconds_or_fail($entry, $token, 'a TTL');
    }
    elsif ($token =~ /\A$CLASS\z/ && !$has_class) {
      _parse_error($entry, "class $token is not supported, only IN") if uc $token ne 'IN';
      $has_class = 1;
    }
    elsif ($token =~ /\A(?!$CLASS\z)[A-Za-z][A-Za-z0-9-]*\z/) {
      return ($ttl, uc $token);
    }
    else {
      _parse_error($entry, "'$token' found where the record type should be");
    }
  }
  return _parse_error($entry, 'the record has no type');
}

# Seconds from a plain number or from the units BIND accepts, as in 1h30m. Not a TTL: undef.
sub _seconds {
  my ($text) = @_;
  return if $text !~ /\A(?:\d+[smhdw]?)+\z/i;
  my $seconds = 0;
  while ($text =~ /(\d+)([smhdw]?)/gi) {
    $seconds += $1 * ($SECONDS_IN{ lc $2 } // 1);
  }
  return $seconds <= $MAX_TTL ? $seconds : undef;
}

# The complete form of a name as the v2 API has it, with no dot at the end: '@' is the origin,
# a name that ends with a dot is already complete, and any other is under the origin. A name
# with quotes in it is not a name: undef.
sub _full_name {
  my ($name, $origin) = @_;
  return                     if $name =~ /"/;
  return $origin             if $name eq q{@};
  return $name               if $name eq q{.};
  return $name =~ s/[.]\z//r if $name =~ /(?<!\\)(?:\\\\)*[.]\z/;
  return $origin eq q{.} ? $name : "$name.$origin";
}

# Names inside the data end with a dot, which is how the server writes them.
sub _complete_names {
  my ($type, $origin, @data) = @_;
  return @data if $data[0] eq q{\\#};
  for my $position (grep { $_ < @data } @{ $NAME_FIELDS{$type} // [] }) {
    my $name = _full_name($data[$position], $origin) // next;
    $data[$position] = _with_dot($name);
  }
  return @data;
}

sub _with_dot {
  my ($name) = @_;
  return $name eq q{.} ? $name : "$name.";
}

# The times of an SOA may have units too. The server gives them in seconds.
sub _soa_in_seconds {
  my ($entry, @data) = @_;
  _parse_error($entry, 'an SOA record has two names and five numbers') if @data != $SOA_FIELDS;
  for my $position (@SOA_TIME_FIELDS) {
    $data[$position] = _seconds_or_fail($entry, $data[$position], 'a time for an SOA record');
  }
  return @data;
}

sub _seconds_or_fail {
  my ($entry, $text, $what) = @_;
  my $seconds = _seconds($text);
  _parse_error($entry, "'$text' is not $what") if !defined $seconds;
  return $seconds;
}

# --- Writing -------------------------------------------------------------------------------

# The layout is the one sent to every server version from 5.0 to 9.1 when the fixtures were
# captured, which all of them took through both APIs: name, TTL when it is not the default,
# IN, type and data separated by tabs, lines ending in CR LF, and the numbers of the SOA in
# parentheses.
sub _record_line {
  my ($self, $record, $default_ttl) = @_;
  my @data = $self->_written_data($record);
  splice @data, 2, 0, '(' if $record->type eq 'SOA';
  push @data, ')' if $record->type eq 'SOA';

  my @fields = ($self->_written_name($record));
  push @fields, $record->ttl if defined $record->ttl && $record->ttl != $default_ttl;
  push @fields, 'IN', $record->type, "@data";
  my $line = join "\t", @fields;
  return defined $record->comment ? "$line ;" . $record->comment : $line;
}

# A record made by hand may hold text that would mean something else in a zone file, such as
# a ';' that starts a comment and cuts the data short without any error from the server. What
# is written has to read back as it was given.
sub _written_name {
  my ($self, $record) = @_;
  my $name = $self->_name_in_zone($record->name);
  $name = _with_dot($record->name) if !defined $name;
  my ($entry)   = eval { SimpleDNSPlus::ZoneFile::Lexer::entries($name) };
  my $is_a_word = $entry && "@{$entry->{tokens}}" eq $name;
  my $read_back = _full_name($name, $self->{zone}) // q{};
  _refuse('name', q{The name '} . $record->name . q{' cannot be written in a zone file})
    if !$is_a_word || lc $read_back ne lc $record->name || $name =~ /\A[\$]/;
  return $name;
}

sub _written_data {
  my ($self, $record) = @_;
  my @entries = eval { SimpleDNSPlus::ZoneFile::Lexer::entries($record->data) };
  _refuse('data', sprintf q{The data of the %s record '%s' cannot be written in a zone file},
    $record->type, $record->name)
    if @entries != 1 || defined $entries[0]{comment};
  return @{ $entries[0]{tokens} };
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::ZoneFile - Reads and writes the zone files of Simple DNS Plus

=head1 SYNOPSIS

  use SimpleDNSPlus::ZoneFile;

  # Read one
  my $zone_file = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => $text);

  printf "Default TTL %d, SOA %s\n", $zone_file->default_ttl, $zone_file->soa->data;
  for my $record ($zone_file->records) {
    printf "%s %d %s %s\n", $record->name, $record->ttl, $record->type, $record->data;
  }

  # Build one
  my $new = SimpleDNSPlus::ZoneFile->new(zone => 'example.org', default_ttl => 3600);
  $new->add_record(
    name => 'example.org',
    type => 'SOA',
    data => 'ns1.example.org. hostmaster.example.org. 2026010101 7200 900 1209600 3600',
  );
  $new->add_record(name => 'example.org',     type => 'NS', data => 'ns1.example.org.');
  $new->add_record(name => 'ns1.example.org', type => 'A',  data => '192.0.2.1');

  my $text_to_send = $new->as_string;

=head1 DESCRIPTION

A zone file is the text form of a DNS zone, in the master file format of RFC 1035. Simple
DNS Plus gives and takes a whole zone in that form, and this class turns the text into
L<SimpleDNSPlus::Record> objects and back.

It reads the two layouts the server writes (the one of versions 5.0 to 5.3 and the one of
6.0 and later) and files written by hand or by other DNS software. It writes one layout,
which every server version from 5.0 to 9.1 accepts.

=head2 What reading does

=over

=item *

Names are completed. A record named C<www> or C<@> in the file of C<example.com> is given as
C<www.example.com> or C<example.com>, the way the HTTP API v. 2 names records. Names inside
the data of the record types that have them (NS, CNAME, MX, SRV, SOA and the like) are
completed too and end with a dot: the C<@> of C<www CNAME @> is given as C<example.com.>.
The data of any other type is left as written, a relative name in it included.

=item *

Every record has its TTL: its own, or the one of the C<$TTL> line that covers it. Units such
as C<1h30m> become seconds, in the TTL and in the times of the SOA. In a file with no C<$TTL>
line, a record with no TTL takes the one of the record before it, and the SOA takes its own
last number.

=item *

The data is otherwise kept as written, with single spaces between its parts and with quotes
and backslash escapes untouched. It is not checked against the record type, so a record of a
type the server does not have, or in the generic form of RFC 3597
(C<TYPE65534 \# 4 0A000001>), is read like any other.

=item *

A comment on the line of a record is the comment of that record. Other comments are dropped:
lines that are only a comment, and the comments of a record written over several lines, such
as the ones the server puts next to each number of the SOA.

=item *

C<$ORIGIN> and C<$TTL> are followed. C<$INCLUDE> and C<$GENERATE> are refused, and so is any
class but C<IN>.

=back

The text is not decoded or encoded: it is handled as the characters it is given as.

=head2 What reading does not do

It does not tell whether the server would accept the file. A server drops the records whose
type it does not have without saying so; see F<docs/api-by-version.md> in the repository.

=head1 METHODS

=head2 new

  my $zone_file = SimpleDNSPlus::ZoneFile->new(zone => 'example.com');

Builds a zone file to fill with L</add_record>. Named arguments:

=over

=item zone

The name of the zone. A dot at the end is accepted and removed. Required.

=item default_ttl

The TTL in seconds of the records that have none, written as the C<$TTL> line. Without it the
TTL of the SOA record is used, or the last number of the SOA.

=item records

A reference to a list of L<SimpleDNSPlus::Record> objects to start with, each added as
L</add_record> does.

=back

=head2 parse

  my $zone_file = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => $text);

Reads the text of a zone file. C<zone> is the name of the zone the file is for: the files of
Simple DNS Plus do not say it, and relative names are completed with it until a C<$ORIGIN>
line says otherwise. Both arguments are required.

A text with no records gives a zone file with none, which is what the server returns for a
secondary zone that was never transferred. A text that is not a zone file is refused with a
L<SimpleDNSPlus::Error::Parse>, whose C<line_number> is the line with the problem. So is a
file with two SOA records, or with an SOA that is not for the zone.

Records with a name outside the zone are kept, as they are in the file.

=head2 zone

The name of the zone, without a dot at the end.

=head2 default_ttl

The default TTL in seconds: the one given to L</new>, or the first C<$TTL> of the text that
was read. C<undef> when there is none.

=head2 soa

The SOA record, or C<undef> when there is none yet.

=head2 records

The records as a list of L<SimpleDNSPlus::Record> objects, in the order of the file, the SOA
included.

=head2 add_record

  $zone_file->add_record(name => 'www.example.com', type => 'A', data => '192.0.2.10');
  $zone_file->add_record($record);

Adds a record at the end and returns it. It takes a L<SimpleDNSPlus::Record>, or the named
values L<SimpleDNSPlus::Record/new> takes.

The name is the full name and has to be in the zone. An SOA record has to be named as the
zone and have its seven fields, the last five in plain numbers, and there can be only one.
Anything else is refused with a L<SimpleDNSPlus::Error::Invalid>.

=head2 text

  my $text = $zone_file->text;
  print {$backup} $zone_file;

The zone file as text, which is also what the object gives wherever it is used as text. For
a zone file made by L</parse> it is the text that was read, exactly as it was given, until
a record is added. From then on, and for a zone file made by L</new>, it is what
L</as_string> gives, and the empty text while there are no records.

The object is always true, one with no records too.

=head2 as_string

  my $text = $zone_file->as_string;

The zone file as text, with lines ending in CR LF: the C<$TTL> line, the SOA record, and the
other records in the order they were added. Names in the zone are written relative to it, a
TTL is written only where it is not the default, and the parts of the data are separated by
single spaces.

A zone file with no SOA record is refused with a L<SimpleDNSPlus::Error::Invalid>, and so
nothing empty is ever produced: an empty zone file stops the service of Simple DNS Plus
8.0. A record whose name or data would not read back as given (a C<;> outside quotes, a
quote that is not closed) is refused the same way.

=head1 SEE ALSO

L<SimpleDNSPlus::Record>, L<SimpleDNSPlus::ZoneFile::Lexer>.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
