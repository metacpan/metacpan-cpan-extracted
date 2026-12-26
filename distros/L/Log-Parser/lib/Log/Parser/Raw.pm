package Log::Parser::Raw;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off

=pod

=head1 NAME

Log::Parser::Raw - No-op line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::Raw ();

    my $parsed = Log::Parser::Raw::parse($line);

=head1 DESCRIPTION

The escape hatch for logs no other parser fits. The whole chomped line
becomes the message and nothing else is claimed...

    - message :: The line.

    - format :: raw.

This parser never fails on defined input, so a count of the lines it could
not parse is always zero... do not read that as a sign of health. It is also
never picked by the format sniffing of the combined C<syslog> parser, as it
would swallow every line the other parsers reject. It is only used when asked
for by name.

=cut

=head1 FUNCTIONS

=head2 parse

Parses, so to speak, a single line.

    my $parsed = Log::Parser::Raw::parse($line);

=cut

sub parse {
	my ($line) = @_;

	if ( !defined($line) ) {
		return undef;
	}
	chomp($line);

	return {
		'format'  => 'raw',
		'message' => $line,
	};
} ## end sub parse

1;
