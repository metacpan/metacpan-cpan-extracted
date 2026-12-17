package Monitoring::Sneck::DangerNoodle::Evidence;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Encode                 qw(encode);
use Digest::SHA            qw(sha256_hex);
use IO::Compress::Gzip     qw(gzip $GzipError);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Evidence - evidence documents, rendered and hashed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Evidence qw(render content_hash);

    my $bytes = render( $document, 'markdown' );
    my $hash  = content_hash($bytes);

=head1 DESCRIPTION

A evidence document is what DangerNoodle knows of a set of instances at
one moment, their inventory, drift, vulnerabilities, compliance, the
waivers and exceptions covering them, the keys their agents trust, and
who ran what on them, as one file. The server keeps a gzipped copy and
logs its SHA-256 to the audit log, so a copy handed to a auditor can
later be shown to be the one made then. It may also be signed with
C<ssh-keygen -Y sign> under the C<dangernoodle-evidence> namespace.

The hash, the copy kept, and any signature are all of the exact bytes
of the format picked when it was made, JSON, Markdown, or text. JSON is
ASCII only with sorted keys. Markdown and text are UTF-8.

The document handed to L</render> is a hash ref with the keys below.

- version :: 1.

- id :: The evidence ID.

- label :: The group it is of when split by group, otherwise undef.

- created, created_by :: When and by whom.

- server_version :: The DangerNoodle version that made it.

- filter :: The instance filter as given.

- since :: The start of the period jobs are from.

- sections :: The sections it has, any of instance, inventory, drift,
vulns, compliance, waivers, jobs, and trust.

- waivers, vuln_exceptions :: With the waivers section, array refs of
the central compliance waivers and vulnerability exceptions matching
any of its instances, each with C<instances>, the full names of its
instances they match.

- instances :: Array ref of a hash ref for each instance, sorted by
full name, with C<full_name> and, for each section it has, that
section's data...

- instance :: Hash ref of what C<instance show> gives.

- inventory :: Hash ref of each inventory type to its rows. An area
section, see AREAS in L<Monitoring::Sneck::DangerNoodle::Inventory>,
is only there if the instance has rows of it or it was asked for, each
row being its fields plus C<key>, C<first_seen>, C<last_seen>, and the
like.

- drift :: Hash ref of C<system>, its CMDB system or undef, and
C<rows>, as C<cmdb drift> gives them.

- vulns :: Array ref of its findings, as C<vuln list> gives them.

- compliance :: Hash ref of C<status> and C<results>, as
C<compliance show> gives them.

- jobs :: Array ref of each of its tasks in the period, with the job
it is of, who made it, who signed it, and how it went.

- trust :: Hash ref of C<keys>, the keys its agent trusts, as
C<trust list> gives them, and C<settings>, its agent settings.

=cut

# Sections a document may have.
our @SECTIONS = qw(instance inventory drift vulns compliance waivers jobs trust);

# Formats a document may be made in.
our @FORMATS = qw(json markdown text);

# File extension for each format.
our %EXTENSIONS = ( json => 'json', markdown => 'md', text => 'txt' );

# Version of the document layout.
our $DOCUMENT_VERSION = 1;

# Headings for each section and top level table.
our %TITLES = (
	instance        => 'Instance',
	inventory       => 'Inventory',
	drift           => 'Drift',
	vulns           => 'Vulnerabilities',
	compliance      => 'Compliance',
	waivers         => 'Compliance waivers',
	vuln_exceptions => 'Vulnerability exceptions',
	jobs            => 'Jobs',
	trust           => 'Trust',
	settings        => 'Agent settings',
);

# Columns of each table to put first, the rest following sorted.
our %COLUMN_ORDER = (
	drift   => [qw(kind name status wanted have why)],
	vulns   => [qw(package version vuln_id severity fixed_version exposure exposed_on overdue exception_id)],
	results => [qw(name state framework control severity waived_by waiver_id)],
	jobs    => [
		qw(job_id task_id job_type name created_by signed_by state exit pickup_time start_time end_time verify rolled_back)
	],
	trust           => [qw(source fingerprint status user principals namespaces valid_before active)],
	waivers         => [qw(id description checks controls framework until created_by instances)],
	vuln_exceptions => [qw(id description state vuln_ids cves packages until created_by instances)],
);

use Exporter qw(import);
our @EXPORT_OK = qw(render content_hash pack_content unpack_content file_name);

=head1 FUNCTIONS

=head2 render

Renders a document in a format, C<json>, C<markdown>, or C<text>,
returning the bytes. Dies on a unknown format.

    my $bytes = render( $document, 'text' );

=cut

sub render {
	my ( $document, $format ) = @_;

	$format //= '';
	if ( $format eq 'json' ) {
		return JSON->new->canonical(1)->ascii(1)->pretty(1)->encode($document);
	}
	if ( $format eq 'markdown' ) {
		return encode( 'UTF-8', _markdown($document) );
	}
	if ( $format eq 'text' ) {
		return encode( 'UTF-8', _text($document) );
	}

	die( 'unknown format "' . $format . '", must be one of: ' . join( ', ', @FORMATS ) . "\n" );
} ## end sub render

=head2 content_hash

Returns the SHA-256 of a document's bytes, as hex.

    my $hash = content_hash($bytes);    # 'e3b0c442...'

=cut

sub content_hash {
	my ($bytes) = @_;

	return sha256_hex($bytes);
}

=head2 pack_content

Gzips a document's bytes for keeping. Dies on failure.

    my $packed = pack_content($bytes);

=cut

sub pack_content {
	my ($bytes) = @_;

	my $packed;
	gzip( \$bytes => \$packed, Minimal => 1 ) or die( 'gzip failed: ' . $GzipError . "\n" );

	return $packed;
}

=head2 unpack_content

Undoes L</pack_content>. Dies on failure.

    my $bytes = unpack_content($packed);

=cut

sub unpack_content {
	my ($packed) = @_;

	my $bytes;
	gunzip( \$packed => \$bytes ) or die( 'gunzip failed: ' . $GunzipError . "\n" );

	return $bytes;
}

=head2 file_name

Returns the file name for a evidence document, from its ID, label, and
format.

    file_name( 12, 'web', 'markdown' );    # 'evidence-12-web.md'
    file_name( 13, undef, 'json' );        # 'evidence-13.json'

=cut

sub file_name {
	my ( $id, $label, $format ) = @_;

	my $name = 'evidence-' . $id;
	if ( defined($label) && $label ne '' ) {
		( my $clean = $label ) =~ s/[^A-Za-z0-9._-]+/_/g;
		$name .= '-' . $clean;
	}

	return $name . '.' . ( $EXTENSIONS{$format} // $format );
} ## end sub file_name

# _header_pairs
#
# Gives the header of a document as name and value pairs, for the
# Markdown and text renderers.
#
# Args...
#   - document :: The document hash ref, see the DESCRIPTION.
#
# Returns a list of array refs of a name and its value as text.
#
# Example...
#   _header_pairs($document);
#   # ( [ 'id', 12 ], [ 'created', '2026-11-01 12:00:00+00' ], [ 'created by', 'nss:jdoe' ], ... )
sub _header_pairs {
	my ($document) = @_;

	my @pairs = (
		[ 'id',             $document->{id} ],
		[ 'created',        $document->{created} ],
		[ 'created by',     $document->{created_by} ],
		[ 'server version', $document->{server_version} ],
	);
	push( @pairs, [ 'label', $document->{label} ] ) if defined( $document->{label} );
	push( @pairs,
		[ 'since',     $document->{since} ],
		[ 'sections',  join( ', ', @{ $document->{sections} // [] } ) ],
		[ 'filter',    _cell( $document->{filter} // {} ) ],
		[ 'instances', scalar( @{ $document->{instances} // [] } ) ],
	);

	return @pairs;
} ## end sub _header_pairs

# _blocks
#
# Walks a document, turning it into a flat list of blocks for the
# Markdown and text renderers to lay out, so both say the same things in
# the same order.
#
# Args...
#   - document :: The document hash ref, see the DESCRIPTION.
#
# Returns a list of hash refs, each one of...
#   - { heading => text, level => 1 to 4 }
#   - { pairs => [ [ name, value ], ... ] }
#   - { table => name, rows => [ hash refs ] }, name picking the column
#     order from %COLUMN_ORDER
#   - { note => text }
#
# Example...
#   _blocks($document);
#   # ( { heading => 'Evidence 12', level => 1 }, { pairs => [ [ 'id', 12 ], ... ] }, ... )
sub _blocks {
	my ($document) = @_;

	my %has    = map { $_ => 1 } @{ $document->{sections} // [] };
	my @blocks = (
		{ heading => 'Evidence ' . ( $document->{id} // '' ), level => 1 },
		{ pairs   => [ _header_pairs($document) ] },
	);
	if ( $has{waivers} ) {
		foreach my $key (qw(waivers vuln_exceptions)) {
			push( @blocks, { heading => $TITLES{$key}, level => 2 }, _table_block( $key, $document->{$key} ) );
		}
	}

	foreach my $instance ( @{ $document->{instances} // [] } ) {
		push( @blocks, { heading => $instance->{full_name}, level => 2 } );
		foreach my $section (@SECTIONS) {
			next if $section eq 'waivers' || !$has{$section};
			push( @blocks, { heading => $TITLES{$section}, level => 3 } );
			my $data = $instance->{$section};
			if ( $section eq 'instance' ) {
				push( @blocks, { pairs => [ map { [ $_, _cell( $data->{$_} ) ] } sort( keys( %{ $data // {} } ) ) ] } );
			} elsif ( $section eq 'inventory' ) {
				foreach my $type ( sort( keys( %{ $data // {} } ) ) ) {
					push( @blocks, { heading => $type, level => 4 } );
					my $rows = $data->{$type};
					# system is one row, not a list.
					if ( ref($rows) eq 'HASH' ) {
						push( @blocks, { pairs => [ map { [ $_, _cell( $rows->{$_} ) ] } sort( keys( %{$rows} ) ) ] } );
					} else {
						push( @blocks, _table_block( $type, $rows ) );
					}
				} ## end foreach my $type ( sort( keys( %{ $data // {} }...)))
			} elsif ( $section eq 'drift' ) {
				if ( !defined( $data->{system} ) ) {
					push( @blocks, { note => 'No CMDB system.' } );
				} else {
					push( @blocks,
						{ pairs => [ [ 'system', $data->{system} ] ] },
						_table_block( 'drift', $data->{rows} ) );
				}
			} elsif ( $section eq 'compliance' ) {
				push(
					@blocks,
					{
						pairs =>
							[ map { [ $_, _cell( $data->{status}{$_} ) ] } sort( keys( %{ $data->{status} // {} } ) ) ]
					},
					_table_block( 'results', $data->{results} )
				);
			} elsif ( $section eq 'trust' ) {
				push( @blocks, _table_block( 'trust', $data->{keys} ), { heading => $TITLES{settings}, level => 4 } );
				if ( ref( $data->{settings} ) eq 'HASH' ) {
					my $settings = $data->{settings};
					push( @blocks,
						{ pairs => [ map { [ $_, _cell( $settings->{$_} ) ] } sort( keys( %{$settings} ) ) ] } );
				} else {
					push( @blocks, { note => 'Not reported.' } );
				}
			} else {
				push( @blocks, _table_block( $section, $data ) );
			}
		} ## end foreach my $section (@SECTIONS)
	} ## end foreach my $instance ( @{ $document->{instances...}})

	return @blocks;
} ## end sub _blocks

# _table_block
#
# Makes a table block, or a note block saying there is nothing.
#
# Args...
#   - name :: The table name, for %COLUMN_ORDER.
#   - rows :: Array ref of row hash refs, or undef.
#
# Returns one block hash ref, see _blocks.
#
# Example...
#   _table_block( 'drift', [] );    # { note => 'None.' }
sub _table_block {
	my ( $name, $rows ) = @_;

	return { note => 'None.' } if ref($rows) ne 'ARRAY' || !defined( $rows->[0] );

	return { table => $name, rows => $rows };
}

# _columns
#
# Works out the columns of a table, those %COLUMN_ORDER names first, as
# long as some row has them, then the rest sorted.
#
# Args...
#   - name :: The table name.
#   - rows :: Array ref of row hash refs.
#
# Returns a list of column names.
#
# Example...
#   _columns( 'drift', [ { name => 'curl', kind => 'package', extra => 1 } ] );    # ( 'kind', 'name', 'extra' )
sub _columns {
	my ( $name, $rows ) = @_;

	my %seen;
	foreach my $row ( @{$rows} ) {
		$seen{$_} = 1 foreach keys( %{$row} );
	}
	my @columns = grep { delete( $seen{$_} ) } @{ $COLUMN_ORDER{$name} // [] };

	return ( @columns, sort( keys(%seen) ) );
} ## end sub _columns

# _cell
#
# Turns a value into one line of text for a table cell or pair.
#
# Args...
#   - value :: Any value, undef, a string, a JSON boolean, a array ref,
#     or a hash ref.
#
# Returns the text. undef is empty, booleans true or false, arrays their
# items joined by a comma and a space, hashes canonical JSON, and line
# breaks become spaces.
#
# Example...
#   _cell( [ 'a', 'b' ] );       # 'a, b'
#   _cell( { b => 1, a => 2 } );    # '{"a":2,"b":1}'
sub _cell {
	my ($value) = @_;

	my $text;
	if ( !defined($value) ) {
		$text = '';
	} elsif ( JSON::is_bool($value) ) {
		$text = $value ? 'true' : 'false';
	} elsif ( ref($value) eq 'ARRAY' ) {
		$text = join( ', ', map { _cell($_) } @{$value} );
	} elsif ( ref($value) ) {
		$text = JSON->new->canonical(1)->allow_nonref(1)->encode($value);
	} else {
		$text = "$value";
	}
	$text =~ s/[\r\n\t]+/ /g;

	return $text;
} ## end sub _cell

# _markdown
#
# Renders a document as Markdown.
#
# Args...
#   - document :: The document hash ref.
#
# Returns the Markdown as a character string, not yet encoded.
#
# Example...
#   _markdown($document);    # "# Evidence 12\n\n- id :: 12\n..."
sub _markdown {
	my ($document) = @_;

	my @out;
	foreach my $block ( _blocks($document) ) {
		if ( defined( $block->{heading} ) ) {
			push( @out, ( '#' x $block->{level} ) . ' ' . _markdown_escape( $block->{heading} ) );
		} elsif ( defined( $block->{pairs} ) ) {
			push(
				@out,
				join( "\n",
					map { '- ' . $_->[0] . ' :: ' . _markdown_escape( $_->[1] // '' ) } @{ $block->{pairs} } )
			);
		} elsif ( defined( $block->{note} ) ) {
			push( @out, $block->{note} );
		} else {
			my @columns = _columns( $block->{table}, $block->{rows} );
			my @lines   = (
				'| ' . join( ' | ', map { _markdown_cell($_) } @columns ) . ' |',
				'|' . join( '|', map { '---' } @columns ) . '|',
			);
			foreach my $row ( @{ $block->{rows} } ) {
				push( @lines, '| ' . join( ' | ', map { _markdown_cell( _cell( $row->{$_} ) ) } @columns ) . ' |' );
			}
			push( @out, join( "\n", @lines ) );
		} ## end else [ if ( defined( $block->{heading} ) ) ]
	} ## end foreach my $block ( _blocks($document) )

	return join( "\n\n", @out ) . "\n";
} ## end sub _markdown

# _markdown_escape
#
# Escapes the characters Markdown would take as formatting.
#
# Args...
#   - text :: The text.
#
# Returns the text with \ ` * _ [ ] < > and # escaped by a backslash.
#
# Example...
#   _markdown_escape('lib_curl*');    # 'lib\_curl\*'
sub _markdown_escape {
	my ($text) = @_;

	$text = "$text";
	$text =~ s/([\\`*_\[\]<>#])/\\$1/g;

	return $text;
}

# _markdown_cell
#
# Escapes text for a Markdown table cell, as _markdown_escape does, and
# also the pipe that splits cells.
#
# Args...
#   - text :: The text.
#
# Returns the escaped text.
#
# Example...
#   _markdown_cell('a|b');    # 'a\|b'
sub _markdown_cell {
	my ($text) = @_;

	$text = _markdown_escape($text);
	$text =~ s/\|/\\|/g;

	return $text;
}

# _text
#
# Renders a document as plain text, headings underlined and tables as
# columns lined up with spaces.
#
# Args...
#   - document :: The document hash ref.
#
# Returns the text as a character string, not yet encoded.
#
# Example...
#   _text($document);    # "Evidence 12\n===========\n\nid: 12\n..."
sub _text {
	my ($document) = @_;

	my %underline = ( 1 => '=', 2 => '=', 3 => '-', 4 => '-' );
	my @out;
	foreach my $block ( _blocks($document) ) {
		if ( defined( $block->{heading} ) ) {
			my $heading = $block->{heading};
			if ( $block->{level} == 4 ) {
				push( @out, $heading . ':' );
			} else {
				push( @out, $heading . "\n" . ( $underline{ $block->{level} } x length($heading) ) );
			}
		} elsif ( defined( $block->{pairs} ) ) {
			my $width = 0;
			foreach my $pair ( @{ $block->{pairs} } ) {
				$width = length( $pair->[0] ) if length( $pair->[0] ) > $width;
			}
			my @lines;
			foreach my $pair ( @{ $block->{pairs} } ) {
				my $line = sprintf( '%-*s  %s', $width + 1, $pair->[0] . ':', $pair->[1] // '' );
				$line =~ s/\s+\z//;
				push( @lines, $line );
			}
			push( @out, join( "\n", @lines ) );
		} elsif ( defined( $block->{note} ) ) {
			push( @out, $block->{note} );
		} else {
			my @columns = _columns( $block->{table}, $block->{rows} );
			my @table   = (
				[@columns],
				map {
					my $row = $_;
					[ map { _cell( $row->{$_} ) } @columns ]
				} @{ $block->{rows} }
			);
			my @widths = map { 0 } @columns;
			foreach my $line (@table) {
				foreach my $index ( 0 .. $#columns ) {
					$widths[$index] = length( $line->[$index] ) if length( $line->[$index] ) > $widths[$index];
				}
			}
			splice( @table, 1, 0, [ map { '-' x $_ } @widths ] );
			my @lines;
			foreach my $line (@table) {
				my $text = join( '  ', map { sprintf( '%-*s', $widths[$_], $line->[$_] ) } 0 .. $#columns );
				$text =~ s/\s+\z//;
				push( @lines, $text );
			}
			push( @out, join( "\n", @lines ) );
		} ## end else [ if ( defined( $block->{heading} ) ) ]
	} ## end foreach my $block ( _blocks($document) )

	return join( "\n\n", @out ) . "\n";
} ## end sub _text

1;
