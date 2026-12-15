package Text::MultiMarkdown6::XS;
use strict;
use warnings;

use Carp qw(carp croak);
use Exporter qw(import);

our $VERSION   = '6.001';
our @EXPORT_OK = qw(multimarkdown6);

require XSLoader;
XSLoader::load( __PACKAGE__, $VERSION );

=encoding utf8

=head1 NAME

Text::MultiMarkdown6::XS - Convert MultiMarkdown with the MultiMarkdown-6 C library

=head1 SYNOPSIS

	use Text::MultiMarkdown6::XS qw(multimarkdown6);

	my $html = multimarkdown6( $text );
	my $page = multimarkdown6( $text, { document => 'complete' } );
	my $html = multimarkdown6( $text, { quotes => 'french' } );

	my $version = Text::MultiMarkdown6::XS->mmd_version;

=head1 DESCRIPTION

This module is a thin wrapper around Fletcher T. Penney's
MultiMarkdown-6 C library (L<https://github.com/fletcher/MultiMarkdown-6>).
The library's sources come with this distribution and are compiled
when you build it, so you need a C compiler but no other library.

It only converts a string. L<Text::MultiMarkdown> has the higher-level
interface, such as reading files, and can use this module to do the
conversion. It takes nearly the same options as
L<Text::MultiMarkdown7::XS>.

Input is a Perl character string. If you have UTF-8 bytes, decode them
first. The result is also a character string.

=head2 Functions

=over 4

=item multimarkdown6( TEXT [, OPTIONS ] )

Convert TEXT and return the result. OPTIONS is an optional hash
reference of the settings described in L</Options>. You can import
this function.

=item mmd_version

Return the version of the bundled MultiMarkdown library, such as
C<6.8.0>. This works as a function or as a class method.

=back

=head2 Options

By default, this uses smart quotes, footnotes, and CriticMarkup, as
the C<multimarkdown> program does.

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

MultiMarkdown 6 has no such setting, so this module warns that it
ignores C<language> and converts the text without it. It's accepted
so that options for L<Text::MultiMarkdown7::XS> work here too.

=item critic

What to do with CriticMarkup: C<accept> or C<reject> all the proposed
changes. By default, the library marks them up.

=item compatibility

If true, only handle the original Markdown syntax, as the
C<multimarkdown> program's C<--compatibility> does: no smart quotes,
footnotes, metadata, header labels, or CriticMarkup, and email
addresses are obfuscated.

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
LaTeX, EPUB, and ODT, are not available yet.

=cut

my $C = _constants();

my %Formats = (
	html => $C->{FORMAT_HTML},
	mmd  => $C->{FORMAT_MMD},
	);

my %Quotes = (
	english           => $C->{ENGLISH},
	dutch             => $C->{DUTCH},
	french            => $C->{FRENCH},
	german            => $C->{GERMAN},
	german_guillemets => $C->{GERMANGUILL},
	spanish           => $C->{SPANISH},
	swedish           => $C->{SWEDISH},
	);

my %Documents = (
	auto     => 0,
	complete => $C->{EXT_COMPLETE},
	snippet  => $C->{EXT_SNIPPET},
	);

# The value tells the shim which block-level CriticMarkup pass to run.
my %Critic = (
	accept => [ $C->{EXT_CRITIC} | $C->{EXT_CRITIC_ACCEPT},  1 ],
	reject => [ $C->{EXT_CRITIC} | $C->{EXT_CRITIC_REJECT}, -1 ],
	);

my %Flags = (
	random_note_ids   => $C->{EXT_RANDOM_FOOT},
	random_header_ids => $C->{EXT_RANDOM_LABELS},
	);

# These are the multimarkdown program's defaults, and what its
# --compatibility uses in their place.
my $Default_extensions = $C->{EXT_SMART} | $C->{EXT_NOTES} | $C->{EXT_CRITIC};
my $Compatibility_extensions = $C->{EXT_COMPATIBILITY} | $C->{EXT_NO_LABELS}
	| $C->{EXT_OBFUSCATE} | $C->{EXT_NO_METADATA};

my %Defaults = (
	format        => 'html',
	document      => 'auto',
	quotes        => 'english',
	critic        => undef,
	compatibility => 0,
	map {; $_ => 0 } keys %Flags,
	);

sub multimarkdown6 {
	my( $text, $args ) = @_;
	croak "No text to convert" unless defined $text;
	croak "Options must be a hash reference"
		if defined $args and ref $args ne 'HASH';

	my %options = _options( %{ $args || {} } );

	my $bytes = $text;
	utf8::encode( $bytes );

	my $result = _convert( $bytes, @options{qw(extensions format quotes language critic)} );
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

# Returns the settings for _convert as a list of pairs.
sub _options {
	my %given = @_;

	# MultiMarkdown 6 has no setting for the language of the text it
	# adds, but Text::MultiMarkdown7::XS does, so accept it here too.
	carp "Text::MultiMarkdown6::XS ignores the language option"
		if exists $given{language};
	delete $given{language};

	my %args = ( %Defaults, %given );

	my @unknown = sort grep { ! exists $Defaults{$_} } keys %args;
	croak "Unknown option(s): @unknown" if @unknown;

	my $extensions = $args{compatibility}
		? $Compatibility_extensions : $Default_extensions;

	$extensions |= _choice( 'document', $args{document}, \%Documents );

	my $critic = 0;
	if( defined $args{critic} ) {
		( my $flags, $critic ) = @{ _choice( 'critic', $args{critic}, \%Critic ) };
		$extensions |= $flags;
		}

	foreach my $flag ( keys %Flags ) {
		$extensions |= $Flags{$flag} if $args{$flag};
		}

	return (
		extensions => $extensions,
		format     => _choice( 'format', $args{format}, \%Formats ),
		quotes     => _choice( 'quotes', $args{quotes}, \%Quotes ),
		language   => $C->{LC_EN},
		critic     => $critic,
		);
	}

=head1 SOURCE AVAILABILITY

This module is in Github:

	https://github.com/briandfoy/text-multimarkdown6-xs

=head1 AUTHOR

brian d foy

=head1 COPYRIGHT AND LICENSE

The Perl and XS code is available under the Artistic License 2.0.

The bundled MultiMarkdown-6 library in F<mmd6/> is Copyright (c)
2016-2026 Fletcher T. Penney and is available under the MIT license;
see F<mmd6/LICENSE>. It includes code from other projects under their
own licenses, which the headers of those files describe.

=cut

1;
