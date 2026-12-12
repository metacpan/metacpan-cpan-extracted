package Database::BI::Addresses;

use strict;
use warnings;

our $VERSION = '0.026.0';

use Carp		qw(croak);
use Digest::MD5		qw(md5_hex);
use Encode		qw(encode_utf8);
use File::Path		qw(make_path);
use Mojo::File;
use Mojo::JSON		qw(decode_json encode_json);
use Params::Get;
use Params::Validate::Strict qw(validate_strict);
use Readonly;
use Socket		qw(inet_pton AF_INET AF_INET6);

use Database::BI::I18N ();

# ---------------------------------------------------------------------------
# Where an IP address is, from a file of address ranges: one line a range, its
# first and last address, then what is known of it (DB-IP's free "IP to City
# Lite" and "IP to ASN Lite" files are of this kind).  The file is read once
# from start to end, without unpacking it to disc, and only the lines whose
# range holds an address asked for are read in full.  Each answer is kept in
# a cache file beside the others, keyed by the ranges file's size and time, so
# asking again about the same addresses reads nothing, and new addresses cost
# one more pass.
# ---------------------------------------------------------------------------

Readonly my $CHUNK        => 4 * 1_048_576;	# bytes read at a time
Readonly my $MAX_ADDRESSES => 100_000;		# asked about in one call
Readonly my $SKIP          => '-';		# a column name that leaves the column out

Readonly my %MESSAGES => (
	error_ranges_open    => 'cannot read %s: %s',
	error_ranges_columns => '%s has no header line: name its columns, after the first and last address of each range',
	error_ranges_empty   => '%s holds no address ranges',
	error_ranges_names   => 'the columns of %s must be names: "%s" is not',
	error_too_many       => 'at most %d addresses can be looked up at once, not %d',
);

# _msg($key, @args) -> $text
sub _msg {
	my ($key, @args) = @_;
	return sprintf Database::BI::I18N::text(__PACKAGE__, \%MESSAGES, $key), @args;
}

=head1 NAME

Database::BI::Addresses - What a file of IP address ranges says about some addresses

=head1 VERSION

0.026.0

=head1 SYNOPSIS

  use Database::BI::Addresses;

  my $answer = Database::BI::Addresses->match(
      addresses => [ '192.0.2.7', '2001:db8::1' ],
      file      => '/data/dbip/dbip-city-lite-2026-12.csv.gz',
      columns   => [ qw(- country region city latitude longitude) ],
      cache_dir => '/srv/bi/.bi/addresses',
  );
  # $answer->{columns}  [ country, region, city, latitude, longitude ]
  # $answer->{found}{'192.0.2.7'}  [ 'GB', 'England', 'London', 51.5, -0.12 ]

=head1 DESCRIPTION

A ranges file is a CSV file, optionally gzipped (F<.gz>), whose lines each
start with the first and the last address of a range, IPv4 or IPv6, followed
by what is known about the addresses in it.  DB-IP's free I<IP to City Lite>
(continent, country, region, city, latitude, longitude) and I<IP to ASN Lite>
(the network's number and organisation) are such files, with no header line;
a file whose first line does not start with two addresses has its other
columns named by that line.

The file is streamed once.  An address that lies in two ranges takes the
first.  The reading stops as soon as every address has been found.

=head1 METHODS

=head2 is_address

  my $ok = Database::BI::Addresses->is_address('192.0.2.7');

=head3 API SPECIFICATION

=head4 INPUT

One string.

=head4 OUTPUT

True when it is an IPv4 address in dotted form or an IPv6 address, as written
(no spaces).

=cut

sub is_address {
	shift if _called_on_class(@_);
	my ($text) = @_;
	return 0 unless defined $text && !ref $text && length $text && $text !~ /\s/;
	return defined _pack($text) ? 1 : 0;
}

# _called_on_class(@_) -> $bool
#
# Whether a call came as Database::BI::Addresses->name(...) rather than
# Database::BI::Addresses::name(...): both are allowed, so the first argument
# is dropped only when it names this class (or one built on it).
sub _called_on_class {
	my ($first) = @_;
	return 0 unless defined $first && !ref $first;
	return 1 if $first eq __PACKAGE__;
	return 0 unless $first =~ /\A[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z0-9_]+)+\z/;
	local $@;
	return eval { $first->isa(__PACKAGE__) } ? 1 : 0;
}

# _pack($text) -> the address as bytes (4 or 16), or undef
sub _pack {
	my ($text) = @_;
	return undef unless defined $text && length $text && length $text <= 45;	## no critic (ProhibitExplicitReturnUndef)
	# A strict dotted quad: inet_pton on some systems reads 10.0.0.01 and 1.2.3.
	if ($text =~ /:/) {
		return inet_pton(AF_INET6, $text);
	}
	return undef unless $text =~ /\A(?:(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\z/;	## no critic (ProhibitExplicitReturnUndef)
	return inet_pton(AF_INET, $text);
}

=head2 match

Find each address's range in a ranges file.

=head3 API SPECIFICATION

=head4 INPUT

  addresses  arrayref   the addresses, as text; ones that are not addresses
                        are left out of the answer; required
  file       string     the ranges file (.csv or .csv.gz); required
  columns    arrayref   names for the columns after the first two; "-" leaves
                        one out; optional when the file's first line names them
  cache_dir  string     a folder for remembered answers; optional (no cache)

=head4 OUTPUT

  {
    columns => [ names, in order, without the "-" ones ],
    found   => { address => [ values, in the order of columns ] },
    read    => number of lines read (0 when every answer was remembered),
  }

An address in no range is absent from C<found>.  Croaks, with a sentence for
the reader, when the file cannot be read, has no ranges, has no header and
no C<columns>, or more than 100,000 addresses are asked about.

=head3 FORMAL SPECIFICATION

  match : Address* x File x Name* -> (Name*, Address -> Value*)
  a in dom found  <=>  exists range r in File: first(r) <= a <= last(r)
                       and family(a) = family(r)
  found(a) = fields(first such r) restricted to the named columns

=cut

sub match {
	shift if _called_on_class(@_);
	my $raw   = Params::Get::get_params(undef, \@_) // {};
	my $args  = validate_strict(
		schema => {
			addresses => { type => 'arrayref', optional => 0 },
			file      => { type => 'string',   optional => 0 },
			columns   => { type => 'arrayref', optional => 1, default => undef },
			cache_dir => { type => 'string',   optional => 1, default => undef },
		},
		input => $raw,
	);
	local ($@, $!);

	my %want;
	for my $a (@{ $args->{addresses} }) {
		my $p = _pack($a);
		$want{$a} = $p if defined $p;
	}
	croak _msg('error_too_many', $MAX_ADDRESSES, scalar keys %want) if keys %want > $MAX_ADDRESSES;

	my $file = $args->{file};
	# Opened here, so a file that cannot be read is said at once, even when
	# every answer is remembered; read only when an answer is not.
	my $fh;
	if ($file =~ /\.gz\z/i) {
		require IO::Uncompress::Gunzip;
		$fh = -f $file ? IO::Uncompress::Gunzip->new($file, BlockSize => 1_048_576) : undef;
		croak _msg('error_ranges_open', $file, -f $file ? $IO::Uncompress::Gunzip::GunzipError : 'No such file')
			unless $fh;
	} else {
		open($fh, '<', $file) or croak _msg('error_ranges_open', $file, "$!");
	}
	my @stat  = stat $file or croak _msg('error_ranges_open', $file, "$!");
	my $print = join ':', $stat[7], $stat[9];
	my $named = $args->{columns};
	if ($named) {
		for my $n (@$named) {
			croak _msg('error_ranges_names', $file, $n // '')
				unless defined $n && ($n eq $SKIP || $n =~ /\A[A-Za-z_][A-Za-z0-9_.]*\z/);
		}
	}

	# Answers remembered from earlier passes over this same file.
	my ($cache_file, $cache);
	if (defined $args->{cache_dir} && length $args->{cache_dir}) {
		$cache_file = Mojo::File->new($args->{cache_dir}, md5_hex(encode_utf8($file)) . '.json');
		$cache = eval { decode_json($cache_file->slurp) };
		$cache = undef unless ref $cache eq 'HASH' && ($cache->{print} // '') eq $print
			&& ref $cache->{answers} eq 'HASH' && ref $cache->{fields} eq 'ARRAY';
	}
	$cache //= { print => $print, fields => undef, answers => {} };

	my @asked = grep { !exists $cache->{answers}{$_} } sort keys %want;
	my $read  = 0;
	if (@asked || !defined $cache->{fields}) {
		my ($fields, $answers);
		($fields, $answers, $read) = _scan($fh, $file, { map { $_ => $want{$_} } @asked });
		$cache->{fields} = $fields // [];	# [] when the file has no header
		$cache->{answers}{$_} = $answers->{$_} for @asked;	# undef: in no range
		if ($cache_file) {
			eval {
				make_path($args->{cache_dir});
				$cache_file->spew(encode_json($cache));
				1;
			};	# a cache that cannot be written only costs time
		}
	}

	# The columns: the names given, else the header's, after the two addresses.
	my @header = @{ $cache->{fields} // [] };
	croak _msg('error_ranges_columns', $file) unless $named || @header;
	my @names = $named ? @$named : @header;
	my @keep  = grep { $names[$_] ne $SKIP } 0 .. $#names;

	my %found;
	for my $a (keys %want) {
		my $values = $cache->{answers}{$a} or next;
		$found{$a} = [ map { $values->[$_] } @keep ];
	}
	close $fh;
	return { columns => [ @names[@keep] ], found => \%found, read => $read };
}

# _scan($fh, $file, \%want) -> (\@header_names | undef, \%answers, $lines_read)
#
# One pass over the open file ($file names it in messages).  %want maps an address to its packed form; each
# answer is the list of the line's fields after the first two.
sub _scan {
	my ($fh, $file, $want) = @_;
	local $/ = "\n";
	require Text::CSV;
	my $csv = Text::CSV->new({ binary => 1 });

	# Two spellings of one IPv6 address are one packed address.
	my %addr_of;
	push @{ $addr_of{ $want->{$_} } }, $_ for sort keys %$want;
	my @packed = sort { $a cmp $b } keys %addr_of;
	my (%answers, $header, $lines, $ranges);
	my $left = @packed;
	my $rest = '';
	my $buffer;
	READ: while (1) {
		my $got = $fh->read($buffer, $CHUNK);
		croak _msg('error_ranges_open', $file, "$!") unless defined $got;
		last if $got == 0 && !length $rest;
		$buffer = $rest . $buffer;
		my $end = $got == 0 ? length($buffer) : rindex($buffer, "\n") + 1;
		$rest = substr($buffer, $end);
		for my $line (split /\r?\n/, substr($buffer, 0, $end)) {
			$lines++;
			my ($from, $to) = $line =~ /\A"?([^,"]*)"?,"?([^,"]*)"?(?:,|\z)/;
			my $lo = defined $from ? _pack($from) : undef;
			my $hi = defined $to ? _pack($to) : undef;
			unless (defined $lo && defined $hi && length $lo == length $hi) {
				# The first line names the columns when it holds no range.
				if ($lines == 1 && $csv->parse($line)) {
					my @f = $csv->fields;
					$header = [ @f[2 .. $#f] ];
				}
				next;
			}
			$ranges++;
			next unless $left;
			# The first wanted address at or after the start of the range.
			my ($i, $j) = (0, scalar @packed);
			while ($i < $j) {
				my $m = ($i + $j) >> 1;
				if ($packed[$m] lt $lo) { $i = $m + 1 } else { $j = $m }
			}
			for (my $k = $i; $k < @packed && $packed[$k] le $hi; $k++) {
				next unless length $packed[$k] == length $lo;
				my @these = @{ $addr_of{ $packed[$k] } };
				next if exists $answers{ $these[0] };
				next unless $csv->parse($line);
				my @f = $csv->fields;
				$answers{$_} = [ @f[2 .. $#f] ] for @these;
				$left--;
			}
			last READ unless $left || !defined $ranges;
		}
		last if $got == 0;
	}
	croak _msg('error_ranges_empty', $file) unless $ranges;
	return ($header, \%answers, $lines // 0);
}

1;

__END__

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.

=cut
