# This file is private to LinguINI. It has the code for write, which
# LinguINI loads the first time it's called, so a program that only reads
# doesn't have to compile it.
package LinguINI::Writer;
use v5.36;

our $VERSION = '1.001';

=encoding utf8

=head1 NAME

LinguINI::Writer - private code for LinguINI

=head1 DESCRIPTION

This module is private to L<LinguINI>, which loads it when you call
C<write>. Don't use it yourself. Its subroutines can change at
any time.

=head1 COPYRIGHT AND LICENSE

Copyright © 2026-2027, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

# The line for a key and its value, or die if it wouldn't read back the same.
# Quotes keep a space or backslash at an end, a comment marker, or other
# quotes.
sub _line ( $key, $value, $where ) {
	LinguINI::_croak( "Could not write '$key'$where: the key would not read back the same" )
		if $key eq '' or $key =~ m{\A[ \t;#\[]|[=\n\r]|[ \t](?:\z|[;#][ \t])};
	LinguINI::_croak( "Could not write '$key'$where: it has no value" ) unless defined $value;
	LinguINI::_croak( "Could not write '$key'$where: the value is a reference" ) if ref $value;
	LinguINI::_croak( "Could not write '$key'$where: the value has a line ending" ) if $value =~ tr{\n\r}{};

	$value = '"' . $value =~ s{"}{\\"}gr . '"'
		if $value =~ m{\A[ \t]|[ \t](?:\z|[;#](?:[ \t]|\z))|\\\z|\A"[^"]*(?:(?<=\\)"[^"]*)*"\z};
	return "$key=$value\n";
	}

sub _write ( $self, $target ) {
	LinguINI::_croak( 'No file name' ) unless defined $target and length $target;
	local( $!, $@, $\ );

	# a glob such as *STDOUT isn't a reference
	my $reference = ref $target || ref \$target eq 'GLOB';
	state $rc = require Scalar::Util if $reference;
	my $handle = $reference && defined Scalar::Util::openhandle( $target );
	# an object such as a path object is a path. If it overloads anything,
	# overload.pm is already loaded.
	LinguINI::_croak( 'Not an open filehandle' )
		if $reference and ! $handle
		and ! ( ref $target and $INC{'overload.pm'} and overload::Method( $target, '""' ) );
	my $name = $handle ? 'the filehandle' : "'$target'";

	# Global keys, then each section in order. The keys aren't sorted, since
	# that takes longer. With no space after the =, a value can start with a
	# comment marker.
	my $output = '';
	foreach my $section ( LinguINI::GLOBAL, $self->{order}->@* ) {
		my $keys = $self->{data}{$section} // next;
		my $where = $section eq LinguINI::GLOBAL ? '' : " in section '$section'";
		LinguINI::_croak( "Could not write section '$section': the name would not read back the same" )
			if $section !~ m{\A[^\] \t\n\r][^\]\n\r]*(?<![ \t])\z} or $section =~ m{[;#](?<=[ \t].)[ \t]};
		$output .= "\n" if $where and $output ne '';
		$output .= "[$section]\n" if $where;

		foreach my $key ( keys %$keys ) {
			my $value = $keys->{$key};
			# most keys and values need nothing, and this is a quick way to tell
			$output .= "$key=$value\n", next
				if length $key and length $value and ! ref $value
				and ! ( $key =~ tr{= \t\n\r;#[}{} or $value =~ tr{\t\n\r;#"\\}{} or index( " $value ", '  ' ) >= 0 );
			$output .= _line( $key, $value, $where );
			}
		}

	# A handle that encodes gets characters, and everything else gets UTF-8. A
	# tied handle doesn't encode. Look through a glob, since perl v5.36 finds
	# no layers for an IO reference.
	local *HANDLE;
	*HANDLE = $target if $handle;
	my @layers = tied *HANDLE ? () : PerlIO::get_layers( *HANDLE, output => 1 );
	utf8::encode( $output ) unless @layers && $layers[-1] eq 'utf8';

	my $fh = $handle ? $target : undef;
	# as a string, since open treats some references as in-memory files
	$handle or open $fh, '>:raw', "$target" or LinguINI::_croak( "Could not open $name: $!" );
	print {$fh} $output and ( $handle or close $fh )
		or LinguINI::_croak( "Could not write $name: $!" );

	return 1;
	}

__PACKAGE__;
