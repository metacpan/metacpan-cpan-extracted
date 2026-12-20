package Text::MultiMarkdown7::XS;
use strict;
use warnings;

use Carp qw(croak);
use Exporter qw(import);

our $VERSION   = '7.003';
our @EXPORT_OK = qw(multimarkdown7);

require XSLoader;
XSLoader::load( __PACKAGE__, $VERSION );

=encoding utf8

=head1 NAME

Text::MultiMarkdown7::XS - Convert MultiMarkdown with the MultiMarkdown-7 C library

=head1 SYNOPSIS

	use Text::MultiMarkdown7::XS qw(multimarkdown7);

	my $html = multimarkdown7( $text );
	my $page = multimarkdown7( $text, { document => 'complete' } );
	my $html = multimarkdown7( $text, { quotes => 'french' } );

	my $version = Text::MultiMarkdown7::XS->mmd_version;

=head1 DESCRIPTION

This module is a thin wrapper around Fletcher T. Penney's
MultiMarkdown-7 C library (L<https://github.com/fletcher/MultiMarkdown-7>).
The library's sources come with this distribution and are compiled
when you build it, so you need a C compiler but no other library.

It only converts a string. L<Text::MultiMarkdown> has the higher-level
interface, such as reading files, and can use this module to do the
conversion.

Input is a Perl character string. If you have UTF-8 bytes, decode them
first. The result is also a character string.

=head2 Functions

=over 4

=item multimarkdown7( TEXT [, OPTIONS ] )

Convert TEXT and return the result. OPTIONS is an optional hash
reference of the settings described in L</Options>. You can import
this function.

=item mmd_version

Return the version of the bundled MultiMarkdown library, such as
C<7.0.0-beta.2>. This works as a function or as a class method.

=back

=head2 Options

=over 4

=item format

The output format: C<html> (the default) or C<mmd>. With C<mmd>, the
result is the MultiMarkdown source itself, after any CriticMarkup
changes from C<critic>.

=item document

C<auto> (the default) lets the library decide: it makes a complete
document when the text has metadata, and a snippet otherwise.
C<complete> always makes a complete document, and C<snippet> always
makes a snippet.

=item quotes

The smart quote style: C<english> (the default), C<dutch>, C<french>,
C<german>, C<german_guillemets>, C<spanish>, or C<swedish>.

=item language

The language for the text the library adds itself, such as the
footnote links: C<en> (the default), C<es>, C<de>, C<fr>, C<nl>,
C<sv>, or C<he>.

=item critic

What to do with CriticMarkup: C<accept> or C<reject> all the proposed
changes. By default, the library marks them up.

=item compatibility

If true, only handle the original Markdown syntax.

=item random_note_ids

If true, use random footnote IDs, which avoids collisions when you
put several converted documents on the same page.

=item random_header_ids

If true, use random IDs for headers, for the same reason.

=back

=head2 What this module leaves out

The C library can read other files while it converts: it can
transclude files with C<{{file}}>, and it can embed or store assets
such as images. This module never turns those features on, so it
never reads a file. The library's other output formats, such as
LaTeX, EPUB, and DOCX, are not available yet.

=cut

my $C = _constants();

my %Formats = (
	html => $C->{FORMAT_HTML},
	mmd  => $C->{FORMAT_MMD},
	);

my %Quotes = map {; $_ => $C->{"QUOTES_\U$_"} }
	qw(english dutch french german german_guillemets spanish swedish);

my %Languages = map {; $_ => $C->{"LANGUAGE_\U$_"} }
	qw(en es de fr nl sv he);

my %Documents = (
	auto     => 0,
	complete => $C->{MMD_OPTION_COMPLETE},
	snippet  => $C->{MMD_OPTION_SNIPPET},
	);

my %Critic = (
	accept => $C->{MMD_OPTION_CRITIC_ACCEPT},
	reject => $C->{MMD_OPTION_CRITIC_REJECT},
	);

my %Flags = (
	compatibility     => $C->{MMD_OPTION_COMPATIBILITY},
	random_note_ids   => $C->{MMD_OPTION_RANDOM_NOTE_ID},
	random_header_ids => $C->{MMD_OPTION_RANDOM_HEADER_ID},
	);

my %Defaults = (
	format   => 'html',
	document => 'auto',
	quotes   => 'english',
	language => 'en',
	critic   => undef,
	map {; $_ => 0 } keys %Flags,
	);

# The library packs the format, the smart quote style, and the language
# into the low bits of the options word. The masks say where.
my $Quote_shift    = _lowest_bit( $C->{MMD_SMART_QUOTE_MASK} );
my $Language_shift = _lowest_bit( $C->{MMD_LANGUAGE_MASK} );

sub _lowest_bit {
	my( $mask ) = @_;
	my $bit = 0;
	$bit++ until $mask & ( 1 << $bit );
	return $bit;
	}

sub multimarkdown7 {
	my( $text, $args ) = @_;
	croak "No text to convert" unless defined $text;
	croak "Options must be a hash reference"
		if defined $args and ref $args ne 'HASH';

	my $bytes = $text;
	# The library's string copies stop at a NUL, but it remembers the
	# full length and reads past the copy.
	$bytes =~ s/\0/\x{FFFD}/g;
	utf8::encode( $bytes );

	my $result = _convert( $bytes, _options( %{ $args || {} } ) );
	croak "MultiMarkdown conversion failed" unless defined $result;

	utf8::decode( $result );
	return $result;
	}

sub mmd_version { _mmd_version() }

sub _choice {
	my( $name, $value, $table ) = @_;
	croak "No value for option <$name>" unless defined $value;
	return $table->{$value} if exists $table->{$value};
	croak "Invalid value <$value> for option <$name>; use one of: "
		. join ', ', sort keys %$table;
	}

sub _options {
	my %args = ( %Defaults, @_ );

	my @unknown = sort grep { ! exists $Defaults{$_} } keys %args;
	croak "Unknown option(s): @unknown" if @unknown;

	my $options =
		  _choice( 'format',   $args{format},   \%Formats )
		| _choice( 'quotes',   $args{quotes},   \%Quotes    ) << $Quote_shift
		| _choice( 'language', $args{language}, \%Languages ) << $Language_shift
		| _choice( 'document', $args{document}, \%Documents );

	$options |= _choice( 'critic', $args{critic}, \%Critic )
		if defined $args{critic};

	foreach my $flag ( keys %Flags ) {
		$options |= $Flags{$flag} if $args{$flag};
		}

	return $options;
	}

=head1 SOURCE AVAILABILITY

This module is in Github:

	https://github.com/briandfoy/text-multimarkdown7-xs

=head1 AUTHOR

brian d foy

=head1 COPYRIGHT AND LICENSE

The Perl and XS code is available under the Artistic License 2.0.

The bundled MultiMarkdown-7 library in F<mmd7/> is Copyright (c)
2024-2026 Fletcher T. Penney and is available under the MIT license;
see F<mmd7/LICENSE>. It includes code from other projects under their
own licenses, which the headers of those files describe.

=cut

1;
