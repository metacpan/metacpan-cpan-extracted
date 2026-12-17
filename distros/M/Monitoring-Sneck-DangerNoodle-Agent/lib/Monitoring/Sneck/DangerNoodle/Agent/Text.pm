package Monitoring::Sneck::DangerNoodle::Agent::Text;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Encode qw(decode encode);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Text - moves data between text and bytes where the agent meets System::InvAndConf

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Text;

    my $report  = Monitoring::Sneck::DangerNoodle::Agent::Text::to_text($collected);
    my $details = Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes( $task->{job_details} );

=head1 DESCRIPTION

The agent holds text as characters, as JSON and the server do.
L<System::InvAndConf> and L<System::Tasks> work with the OS, so they
take and give bytes, file contents, command output, and file names as
they are. These convert between the two where data crosses, what they
collected on the way out and what they are told on the way in.

Both walk hashes, their keys too, and arrays, and return a new copy,
leaving what they were given alone. Only strings with a character of
0x80 or above are changed, so numbers and ASCII come back as they were.
Anything blessed, such as a JSON boolean, and other refs are kept as is.

=head1 FUNCTIONS

=head2 to_text

Returns a copy with each string that is valid UTF-8 decoded to
characters. Strings that are not, such as a Latin-1 comment in
C</etc/passwd>, or that are already characters, such as a SSID
L<System::InvAndConf> decoded, are left as they are, so one odd byte
can not break a report.

    my $text = to_text( { comment => "Jos\xC3\xA9" } );    # { comment => "Jos\x{e9}" }

=cut

sub to_text {
	my ($data) = @_;

	return _convert( $data, \&_string_to_text );
}

=head2 to_bytes

Returns a copy with each string encoded as UTF-8 bytes.

    my $bytes = to_bytes( { comment => "Jos\x{e9}" } );    # { comment => "Jos\xC3\xA9" }

=cut

sub to_bytes {
	my ($data) = @_;

	return _convert( $data, \&_string_to_bytes );
}

# _convert
#
# Walks data for to_text and to_bytes, making a copy with each string,
# hash keys included, passed through the converter given.
#
# Args...
#   - data :: What to convert, a string, number, undef, or a array or hash
#     ref of those, nested to any depth.
#   - converter :: Code ref taking a string and returning it converted, or
#     undef if it needs no change.
#
# Returns the copy. A value needing no change is put in it as given, as
# the converters work on a copy, and matching a number against a regex
# would give it a string form, which JSON then writes as a string.
# Blessed refs, such as JSON booleans, and refs other than plain arrays
# and hashes are put in the copy as they are.
#
# Example...
#   _convert( { "caf\xC3\xA9" => ["\xC3\xA9"] }, \&_string_to_text );
#   # { "caf\x{e9}" => ["\x{e9}"] }
sub _convert {
	my ( $data, $converter ) = @_;

	return $data if !defined($data);
	my $type = ref($data);
	if ( $type eq '' ) {
		return $converter->($data) // $data;
	}
	if ( $type eq 'ARRAY' ) {
		return [ map { _convert( $_, $converter ) } @{$data} ];
	}
	if ( $type eq 'HASH' ) {
		my %copy;
		foreach my $key ( keys( %{$data} ) ) {
			$copy{ $converter->($key) // $key } = _convert( $data->{$key}, $converter );
		}
		return \%copy;
	}

	return $data;
} ## end sub _convert

# _string_to_text
#
# Decodes a string as UTF-8 for to_text, if it is valid UTF-8.
#
# Args...
#   - string :: The string, of bytes or of characters.
#
# Returns the decoded characters, or undef if it is all ASCII, not valid
# UTF-8, or already has characters above 0xFF, as then it is text already.
#
# Example...
#   _string_to_text("caf\xC3\xA9");    # "caf\x{e9}"
#   _string_to_text("caf\xE9");        # undef, not UTF-8
sub _string_to_text {
	my ($string) = @_;

	return undef if $string !~ /[^\x00-\x7F]/;

	return scalar( eval { decode( 'UTF-8', $string, Encode::FB_CROAK | Encode::LEAVE_SRC ) } );
}

# _string_to_bytes
#
# Encodes a string's characters as UTF-8 for to_bytes.
#
# Args...
#   - string :: The string of characters.
#
# Returns the UTF-8 bytes, or undef if it is all ASCII.
#
# Example...
#   _string_to_bytes("caf\x{e9}");    # "caf\xC3\xA9"
#   _string_to_bytes("cafe");          # undef
sub _string_to_bytes {
	my ($string) = @_;

	return undef if $string !~ /[^\x00-\x7F]/;

	return encode( 'UTF-8', $string );
}

1;
