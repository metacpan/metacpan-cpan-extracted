package Monitoring::Sneck::DangerNoodle::YAML;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Exporter 'import';
use JSON         ();
use Scalar::Util qw(refaddr);
use YAML::XS     ();
use Monitoring::Sneck::DangerNoodle::Names qw(strip_error);

our @EXPORT_OK = qw(load_yaml);

=head1 NAME

Monitoring::Sneck::DangerNoodle::YAML - reads the config and files_dir YAML files

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::YAML qw(load_yaml);

    my ( $parsed, $error ) = load_yaml($raw);
    die( 'bad file: ' . $error ) if !defined($parsed);

=head1 DESCRIPTION

Parses the YAML of the config file and of the templates, crons, and steps
files in C<files_dir>, via L<YAML::XS>, refusing what those files have
no use for, so mistakes show instead of being quietly taken.

=head1 FUNCTIONS

=head2 load_yaml

Parses YAML holding a single mapping.

- raw :: The YAML, as UTF-8 bytes, as read from the file.

Returns the parsed hash ref and undef, or undef and the reason it was
refused as a one line string. An empty file, or one of only comments,
is an empty hash ref.

The data comes back in the shape the rest of DangerNoodle takes:

- Booleans are L<JSON::PP::Boolean> objects, as L<JSON> gives them.

- Strings, keys included, are UTF-8 bytes, not characters.

- Numbers are strings, such as C<"60">, as YAML::XS gives them.

Refused are:

- More than one document, or a top level that is not a mapping.

- Nulls, such as C<key:> with nothing after it, C<~>, or C<null>. Quote
C<""> for a empty string.

- Aliases to a mapping or list, a C<*name> to a C<&name> anchor, so
nothing is shared or loops. An alias to a plain value is a copy, so is
fine.

- A key given twice in the same mapping.

- Code and regexp tags, such as C<!!perl/code>.

Objects are never made, so a tag such as C<!!perl/hash:Foo> gives a
plain mapping.

    my ( $parsed, $error ) = load_yaml("run_timeout: 60\nenabled: true\n");
    # ( { run_timeout => '60', enabled => JSON::true() }, undef )

    ( $parsed, $error ) = load_yaml("run_timeout:\n");
    # ( undef, '"run_timeout" has no value' )

=cut

sub load_yaml {
	my ($raw) = @_;

	my @documents;
	{
		local $YAML::XS::Boolean             = 'JSON::PP';
		local $YAML::XS::LoadBlessed         = 0;
		local $YAML::XS::ForbidDuplicateKeys = 1;
		@documents = eval { YAML::XS::Load($raw) };
	}
	if ( $EVAL_ERROR ne '' ) {
		# YAML::XS errors span several lines, under a heading saying it is one.
		# Most are lower case already, but not its own, such as "Duplicate key".
		my $error = strip_error($EVAL_ERROR);
		$error =~ s/\AYAML::XS(?:::Load)? Error:\s*(?:The problem:)?\s*//;
		$error =~ s/\s+/ /g;
		$error =~ s/ was found at / at /g;
		$error = lcfirst($error);
		return ( undef, $error );
	} ## end if ( $EVAL_ERROR ne '' )
	if ( scalar(@documents) > 1 ) {
		return ( undef, 'it has more than one document' );
	}
	my $document = $documents[0];
	if ( !defined($document) ) {
		return ( {}, undef );
	}
	if ( ref($document) ne 'HASH' ) {
		return ( undef, 'the top level is not a mapping of keys to values' );
	}

	my $copy = eval { _copy( $document, '', {} ) };
	if ( !defined($copy) ) {
		return ( undef, strip_error($EVAL_ERROR) );
	}

	return ( $copy, undef );
} ## end sub load_yaml

# _copy
#
# Deep copies what YAML::XS parsed, checking it on the way, for
# load_yaml. Strings and keys are made UTF-8 bytes. Booleans are kept as
# they are.
#
# Args...
#   - value :: The parsed value: a hash ref, array ref, boolean, or string.
#   - path :: Where the value is, for errors, such as job_details.steps[0],
#     '' for the top level.
#   - seen :: Hash ref of the refaddr of each hash and array copied so
#     far, so a alias, which YAML::XS makes a second ref to the same one,
#     is caught. Starts as {}.
#
# Returns the copy. Dies with a error naming the path for a null, a
# alias, or a object.
#
# Example...
#   _copy( { run => "caf\x{e9}", stream => JSON::true() }, '', {} );
#   # { run => "caf\xc3\xa9", stream => JSON::true() }
sub _copy {
	my ( $value, $path, $seen ) = @_;

	my $where = $path eq '' ? 'the top level' : '"' . $path . '"';
	if ( !defined($value) ) {
		die( $where . " has no value\n" );
	}
	# Checked before the alias check, as YAML::XS gives every true the same ref.
	if ( JSON::is_bool($value) ) {
		return $value;
	}
	if ( !ref($value) ) {
		my $bytes = $value;
		utf8::encode($bytes);
		return $bytes;
	}
	if ( ref($value) ne 'HASH' && ref($value) ne 'ARRAY' ) {
		die( $where . " is not a plain value\n" );
	}
	if ( $seen->{ refaddr($value) } ) {
		die( $where . " is a alias, which is not allowed\n" );
	}
	$seen->{ refaddr($value) } = 1;

	if ( ref($value) eq 'ARRAY' ) {
		my @copy;
		foreach my $index ( 0 .. $#{$value} ) {
			push( @copy, _copy( $value->[$index], $path . '[' . $index . ']', $seen ) );
		}
		return \@copy;
	}
	my %copy;
	foreach my $key ( sort( keys( %{$value} ) ) ) {
		my $key_bytes = $key;
		utf8::encode($key_bytes);
		$copy{$key_bytes}
			= _copy( $value->{$key}, ( $path eq '' ? $key_bytes : $path . '.' . $key_bytes ), $seen );
	}
	return \%copy;
} ## end sub _copy

1;
