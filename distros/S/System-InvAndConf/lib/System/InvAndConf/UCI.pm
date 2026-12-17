package System::InvAndConf::UCI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::UCI - reads OpenWrt UCI config files

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::UCI;

    my $system = System::InvAndConf::UCI::read_config('system');
    my $ntp    = System::InvAndConf::UCI::section( $system, 'ntp' );
    print join( ' ', @{ $ntp->{lists}{server} // [] } ), "\n";

=head1 DESCRIPTION

OpenWrt keeps its config in UCI files under C</etc/config>, such as
C</etc/config/system>, which hold sections like...

    config timeserver 'ntp'
            option enabled '1'
            list server '0.openwrt.pool.ntp.org'

The files are read directly rather than via C<uci>, so nothing is run,
and changes staged with C<uci set> but not committed are not seen, as
they are not in effect either.

Each section is a hash ref of...

- type :: The section type, such as C<timeserver>.

- name :: The section name, such as C<ntp>, or undef for an anonymous
one, which C<uci> shows as C<@system[0]>.

- options :: Hash ref of option names to values.

- lists :: Hash ref of list names to array refs of their values, in
order.

=head1 FUNCTIONS

=head2 read_config

Reads and parses C</etc/config/NAME> under
C<$System::InvAndConf::Util::ROOT>. Returns an array ref of sections as
from L</parse_uci>, or undef if the name is not valid or it can not be
read.

    my $sections = read_config('system');

=cut

sub read_config {
	my ($name) = @_;

	return undef if !defined($name);
	return undef if $name !~ /\A[A-Za-z0-9_\-]+\z/;

	my $text = System::InvAndConf::Util::read_root( '/etc/config/' . $name );
	return undef if !defined($text);

	return parse_uci($text);
} ## end sub read_config

=head2 parse_uci

Parses the text of a UCI config file. Returns an array ref of sections,
in order. Lines before the first section, comments, and lines that are
not C<config>, C<option>, or C<list> are skipped. An option given twice
keeps the last value.

    parse_uci("config system\n\toption hostname 'gw'\n\nconfig timeserver 'ntp'\n\tlist server 'pool.ntp.org'\n");
    # [ { type => 'system', name => undef, options => { hostname => 'gw' }, lists => {} },
    #   { type => 'timeserver', name => 'ntp', options => {}, lists => { server => ['pool.ntp.org'] } } ]

=cut

sub parse_uci {
	my ($text) = @_;

	my @sections;
	my $current;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my $words = split_words($line);
		next if !defined($words);
		next if !@{$words};
		my $keyword = $words->[0];

		if ( $keyword eq 'config' ) {
			next if !defined( $words->[1] );
			$current = {
				type    => $words->[1],
				name    => $words->[2],
				options => {},
				lists   => {},
			};
			push( @sections, $current );
			next;
		}
		next if !defined($current);
		next if !defined( $words->[1] );
		next if !defined( $words->[2] );

		if ( $keyword eq 'option' ) {
			$current->{options}{ $words->[1] } = $words->[2];
		} elsif ( $keyword eq 'list' ) {
			push( @{ $current->{lists}{ $words->[1] } }, $words->[2] );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@sections;
} ## end sub parse_uci

=head2 split_words

Splits a line of a UCI file into its words, as the shell would. Text
in single quotes is taken as is, in double quotes with backslash
escapes, and quoted and bare text next to each other is one word, so
C<'it'\''s'> is C<it's>. A C<#> starting a word starts a comment.
Returns an array ref of the words, or undef if a quote is not closed.

    split_words("\toption name 'it'\\''s here'");    # [ 'option', 'name', "it's here" ]

=cut

sub split_words {
	my ($line) = @_;

	my @words;
	my $word;
	my $rest = $line;
	while ( length($rest) ) {
		if ( $rest =~ s/\A\s+// ) {
			if ( defined($word) ) {
				push( @words, $word );
				undef($word);
			}
			next;
		}
		if ( !defined($word) && $rest =~ /\A#/ ) {
			last;
		}
		if ( $rest =~ s/\A'([^']*)'// ) {
			$word = ( $word // '' ) . $1;
			next;
		}
		if ( $rest =~ s/\A"((?:[^"\\]|\\.)*)"// ) {
			my $quoted = $1;
			$quoted =~ s/\\(.)/$1/g;
			$word = ( $word // '' ) . $quoted;
			next;
		}
		if ( $rest =~ s/\A\\(.)// ) {
			$word = ( $word // '' ) . $1;
			next;
		}
		if ( $rest =~ s/\A([^\s'"\\]+)// ) {
			$word = ( $word // '' ) . $1;
			next;
		}
		# a quote that is not closed
		return undef;
	} ## end while ( length($rest) )
	if ( defined($word) ) {
		push( @words, $word );
	}

	return \@words;
} ## end sub split_words

=head2 section

Returns the section of a name from an array ref of sections, or undef if
there is none.

    my $ntp = section( $sections, 'ntp' );

=cut

sub section {
	my ( $sections, $name ) = @_;

	foreach my $section ( @{ $sections // [] } ) {
		next if !defined( $section->{name} );
		return $section if $section->{name} eq $name;
	}

	return undef;
} ## end sub section

=head2 sections_of_type

Returns an array ref of the sections of a type from an array ref of
sections, in order.

    my $systems = sections_of_type( $sections, 'system' );
    my $hostname = $systems->[0]{options}{hostname};

=cut

sub sections_of_type {
	my ( $sections, $type ) = @_;

	my @matched;
	foreach my $section ( @{ $sections // [] } ) {
		next if $section->{type} ne $type;
		push( @matched, $section );
	}

	return \@matched;
} ## end sub sections_of_type

1;
