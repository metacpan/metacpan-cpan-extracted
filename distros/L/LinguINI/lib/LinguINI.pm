package LinguINI;
use v5.36;

our $VERSION = '1.001';

sub GLOBAL :prototype() { '.' }

=encoding utf8

=head1 NAME

LinguINI - A lean INI file reader and writer

=head1 SYNOPSIS

Read a config file:

	use LinguINI;

	my $config = LinguINI->read_file( 'app.ini' );

Also from a string, or from an open filehandle:

	my $config = LinguINI->read_string( $text );
	my $config = LinguINI->read_fh( $fh );

	my $name = $config->global( 'name' );  # global key
	my $port = $config->get( 'server', 'port' );
	my $same = $config->section( 'server' )->get( 'port' );

Just get a hash:

	my $hash = $config->as_hash;

Set some values and write a file:

	$config->set( 'server', 'port', 8080 );
	$config->section( 'server' )->set( 'host', 'example.com' );
	$config->write( 'app.ini' );           # only the data, no comments

=head1 DESCRIPTION

LinguINI reads UTF-8-encoded INI-style files using only core Perl v5.36 or
later. Input and output are UTF-8, so if you want to use this for other
encodings, you have to do that on your own.

This module aims to be small and fast, so it's not going to waste time
trying to recover from errors and accommodate every feature someone can dream
up. It should be faster than any parser on CPAN for most files.

My particular use needed to remember the order of the sections, so that's
a feature too.

=head2 The format

There's no INI specification that people agree on, so this module makes
some choices.

A file can start with key-value pairs outside of a section. This will be in
the section named with the string in the C<GLOBAL> constant (which is just
a literal dot, C<.>):

	name = example

Keys can be organized into sections:

	[server]
	port = 8080

Beyond that, see L</Config file syntax> for details.

=head2 Reading

The parser gives up on the first error and does not try to recover. Without
that, this could not be as fast as I needed it.

=over 4

=item CLASS->read_file( FILE )

Create an object from C<FILE> by opening it and passing the filehandle to
C<read_fh>. The file must be UTF-8 encoded.

=cut

sub read_file ( $class, $path = undef ) {
	_croak( 'No file name' ) unless defined $path and length $path;

	local $!;
	open my $fh, '<:raw', $path or _croak( "Could not open '$path': $!" );
	return $class->read_fh( $fh, $path );
	}

=item CLASS->read_fh( FILEHANDLE )

Create an object from the contents read from C<FILEHANDLE>. This filehandle
must return raw bytes since C<read_fh> will decode it. The real work is
done by C<_parse>.

=cut

sub read_fh ( $class, $fh = undef, $path = undef ) {
	local( $!, $@, $/ );
	state $rc = require Scalar::Util unless defined $path;
	_croak( 'Not an open filehandle' )
		unless defined $path or defined Scalar::Util::openhandle( $fh );

	my $name = defined $path ? "'$path'" : 'the filehandle';
	$! = 0;
	my $text = readline $fh;
	my $error = $!;  # calling a method on the handle can change it
	# a good read can set $! too
	_croak( "Could not read $name: $error" ) if $error and ( ! defined $text or $fh->error > 0 );
	$text //= '';
	utf8::decode( $text ) or _croak( "Could not read $name: it isn't UTF-8 bytes" );
	return $class->_parse( $text, $path // $name );
	}

=item CLASS->read_string( TEXT )

Call C<_parse> with C<TEXT>, which should be Perl character data.

=cut

sub read_string ( $class, $text = undef ) {
	_croak( 'No text to parse' ) unless defined $text;
	return $class->_parse( $text, 'the string' );
	}

sub _parse ( $class, $text, $source ) {
	$text =~ s/\A\x{FEFF}//;
	_croak( "Lines must end in newlines, but there's a carriage return in $source" )
		if index( $text, "\r" ) >= 0;

	# Remove the comments after values. First, in a value in quotes, put a \r
	# before what looks like a comment marker, to hide it. There's no other \r.
	my $quotes = index( $text, '"' ) >= 0;
	$text =~ s{^(?![ \t]*\[)[^=\n]*+=[ \t]*+"\K([^"\n]*(?:(?<=\\)"[^"\n]*)*)(?="[ \t]*(?:\n|\z)|"[ \t]+[;#](?:[ \t\n]|\z))}
		{ $1 =~ s<(?=[;#])><\r>gr }gme if $quotes and $text =~ m{[;#](?<=[ \t].)[^"\n]*+(?:"|(*SKIP)(*FAIL))};
	$text =~ s{[ \t][;#](?:[ \t][^\n]*)?(?=\n|\z)}{}g
		if index( $text, ';' ) >= 0 or index( $text, '#' ) >= 0;

	# Join lines that end with a \. First remove the other comments, since one
	# can end with a \ too. Then nothing needs the \r, and a joined value might
	# not be in quotes anymore.
	my $unjoined = $text;
	if( index( $text, '\\' ) >= 0 and $text =~ m{\\[ \t]*(?:\n|\z)} ) {
		# looking at a line's first character is a quick way to skip most lines
		$text =~ s{^(?=[ \t\[;#])[ \t]*(?:\[[^\]\n]*\][ \t]*)?\K[;#][^\n]*}{}gm
			if index( $text, ';' ) >= 0 or index( $text, '#' ) >= 0;
		$unjoined = $text;
		$text =~ s{\\[ \t]*(?:\n[ \t]*|\z)}{}g;
		$text =~ tr/\r//d if $quotes;
		}

	my( %config, @order, $section );

	while( 1 ) {
		# A key with a value in quotes. In these two patterns, [=\r] is only ever
		# a =, and ["\r] a ". With a plain = or ", perl looks for one in all
		# the text ahead before each try. The do keeps $1 from the first match.
		( $section //= $config{+GLOBAL} //= {} )->{$1} = do { $2 =~ s{\\(?=")|\r}{}gr }, next
			if $quotes and $text =~ /\G[ \t]*([^= \t\n;#\[](?:[^=\n]*[^= \t\n])?)[ \t]*[=\r][ \t]*["\r]([^"\n]*(?:(?<=\\)"[^"\n]*)*)["\r][ \t]*(?:\n|\z)/gc;

		# any other key and its value
		( $section //= $config{+GLOBAL} //= {} )->{$1} = $2, next
			if $text =~ /\G[ \t]*([^= \t\n;#\[](?:[^=\n]*[^= \t\n])?)[ \t]*[=\r][ \t]*([^\n]*[^ \t\n]|)[ \t]*(?:\n|\z)/gc;

		# Blank lines and comments. With + for the count, perl v5.36 warns about
		# more than 65,534 of them. The next match takes any that are left.
		next if $text =~ /\G(?:[ \t]*(?:[;#][^\n]*)?\n){1,1000}/gc;

		# a section header. push returns a true value.
		$section = $config{$1} // ( push( @order, $1 ) && ( $config{$1} = {} ) ), next
			if $text =~ /\G[ \t]*\[[ \t]*(?!\.[ \t]*\])([^\] \t\n](?:[^\]\n]*[^\] \t\n])?)[ \t]*\][ \t]*(?:[;#][^\n]*)?(?:\n|\z)/gc;

		# the end, perhaps after a last line with no line ending
		last if $text =~ /\G[ \t]*(?:[;#][^\n]*)?\z/gc;

		# go past the good lines as they were before joining
		my $good = substr( $text, 0, pos( $text ) // 0 ) =~ tr/\n//;
		my @lines = split /\n/, $unjoined, -1;
		my $number = 1;
		while( $good-- ) { 1 while $lines[ $number++ - 1 ] =~ m{\\[ \t]*\z} }
		my $line = $text =~ /\G([^\n]*)/ ? $1 =~ tr{\r}{}dr : '';
		_croak( "Syntax error at line $number of $source: '$line'" );
		}

	return bless { data => \%config, order => \@order }, $class;
	}

sub _croak ( $message ) {
	my( $i, @from ) = 0;
	while( my @caller = caller $i++ ) {
		@from = @caller;
		last unless $from[0] =~ /\ALinguINI(?:::|\z)/ or $from[0]->isa( 'LinguINI' );
		}
	die "$message at $from[1] line $from[2].\n";
	}

=back

=head2 Getting values

Getting something that isn't there returns C<undef> and doesn't add it.
For example, C<< $config->get( 'nope', 'port' ) >> returns C<undef>. Since
C<section> returns C<undef> for a section that isn't there,
C<< $config->section( 'nope' )->get( 'port' ) >> dies.

=over 4

=item GLOBAL

The constant C<.>, which is the name of the section that has the global
keys. Call it as C<< LinguINI->GLOBAL >>.

=item get( SECTION, KEY )

Returns the value of C<KEY> in C<SECTION>, or C<undef>. Use C<GLOBAL>
as the section for a global key.

=cut

sub get ( $self, $section, $key ) {
	return $self->{data}{$section} && $self->{data}{$section}{$key};
	}

=item global( KEY )

Returns the value of the global key C<KEY>.

=cut

sub global ( $self, $key ) {
	return $self->get( GLOBAL, $key );
	}

=item section( NAME )

Returns an object for the section C<NAME>, or C<undef> if there's no
such section.

=cut

sub section ( $self, $name ) {
	return $self->{data}{$name} && bless $self->{data}{$name}, 'LinguINI::Section';
	}

sub LinguINI::Section::get ( $self, $key ) {
	return $self->{$key};
	}

=item sections

Returns the list of section names in the order they were defined. C<GLOBAL>
isn't in the list. In scalar context, returns the number of names in the list.

=cut

sub sections ( $self ) {
	return $self->{order}->@*;
	}

=item as_hash

Returns a new, plain hash of hashes, with the global keys under C<.>.
Nothing in it is an object, and changing it doesn't change the object
it came from.

=cut

sub as_hash ( $self ) {
	return +{ map +( $_ => { $self->{data}{$_}->%* } ), keys $self->{data}->%* };
	}

=back

=head2 Setting and writing

All values are Perl character data.

=over 4

=item set( SECTION, KEY, VALUE )

Set the value of C<KEY> in C<SECTION> to C<VALUE>:

	$config->set( 'server', 'port', 8080 );
	$config->set( LinguINI->GLOBAL, 'name', 'app' );

This is also available through the object returned by C<section>:

	$config->section( 'server' )->set( 'port', 8080 );

=cut

sub set ( $self, $section, $key, $value ) {
	push $self->{order}->@*, $section
		unless $section eq GLOBAL or $self->{data}{$section};
	$self->{data}{$section}{$key} = $value;
	return 1;
	}

sub LinguINI::Section::set ( $self, $key, $value ) {
	$self->{$key} = $value;
	return 1;
	}

=item write( PATH ), write( FH )

Write the config data to either C<PATH>, or C<FH>. The order of sections
is preserved from the original reading. Values with special characters are
quoted. Anything not supported makes C<write> die.


=cut

sub write ( $self, $target = undef ) {
	local( $!, $@ );
	state $rc = require LinguINI::Writer;
	return LinguINI::Writer::_write( $self, $target );
	}

=back


=head2 Config file syntax

	Input                        Result
	---------------------------  ------------------------------------------
	key = value                  split at the first "="
	key =                        the value is an empty string
	[name]                       starts a section, which exists even with
	                             no keys
	[name] ; comment             the comment is ignored, and "#" works too
	; comment    # comment       ignored, with or without leading space
	key = a ; comment            the value is "a", and "#" works too
	key = ; comment              the value is an empty string
	key = #fff                   the value is "#fff"
	key = a;b    key = a ;b      the values are "a;b" and "a ;b"
	key = "a ; b"                the value is a ; b, without the quotes
	key = "a \"b\""              the value is a "b"
	key = "C:\new"               the value is C:\new
	key = "a" "b"                the value is "a" "b", with all the quotes
	key = a \                    the line continues on the next one, so the
	    b                        value is "a b"
	key = "C:\dir\"              the value is C:\dir\
	key[] = a                    the key is "key[]"
	a repeated key               the last one wins
	a repeated section           the keys are merged
	key (with no "=")            error
	= value                      error
	[]    [name    [a]b]         error
	[.]                          error, since "." is for global keys
	[name] text                  error

=over 4

=item *

After a value, C<;> or C<#> starts a comment only with a space or tab
before it, and a space, a tab, or the end of the line after it. That
keeps colors such as C<#fff> and URLs such as C<http://h/#frag> whole.

=item *

Double quotes around a whole value aren't part of the value. Everything inside
the quotes are literals, except for C<\">, which escapes a literal double quote.

=item *

If there's any other quote between them, without a backslash, or anything
but a comment after them, then the quotes are ordinary characters. So are
single quotes, and the quotes and backslashes in a value that isn't in
quotes.

=item *

A C<\> at the end of a line, or right before its comment, continues the line on
the next one. The C<\> and the spaces and tabs that start the next line go away.
To end a value with a C<\>, put the value in quotes.

=item *

A key or a section name can't be in quotes, and can't have a comment in it:
C<[a ; b]> is an error.

=item *

After a section header, a comment needs no space around its C<;> or
C<#>.

=item *

Spaces and tabs around section names, keys, and values are trimmed.
Other whitespace, such as a no-break space, stays.

=item *

Lines end in newlines. C<\r\n> is not converted, and a C<\r> anywhere is an
error.

=item *

A byte order mark at the start is ignored. In a string for C<read_string>,
that's the character C<U+FEFF>.

=item *

Section names and keys are case-sensitive.

=back

=head1 SEE ALSO

=over 4

=item L<LinguINI::Lint>

=item L<lintguini>

=item L<Config::Tiny>

=item L<Config::IniFiles>

=item L<Config::INI>

=back

=head1 SOURCE AVAILABILITY

This source is in GitHub:

	https://github.com/briandfoy/linguini

=head1 AUTHOR

brian d foy, C<< <briandfoy@pobox.com> >>

=head1 COPYRIGHT AND LICENSE

Copyright © 2026-2027, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

__PACKAGE__;
