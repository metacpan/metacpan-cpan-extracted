package Games::TF2::Server::Rcon::LogLine;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Rcon::LogLine :strict(params) {
	use Encode qw(decode);

	field $date :param :reader = undef;
	field $time :param :reader = undef;
	field $text :param :reader;

	# The line of one log datagram of srcds: four 0xFF bytes, "R" (or "S"
	# and the sv_logsecret), "L MM/DD/YYYY - HH:MM:SS: ", the text, a line
	# break and a NUL byte. undef for any other datagram.
	method parse :common ($datagram) {
		return undef unless $datagram =~ /\A\xFF{4}(?:R|S[0-9]*)L (.*)\z/s;
		my $line = decode( 'UTF-8', $1 ) =~ s/[\0\r\n]+\z//r;
		return $class->new( date => $1, time => $2, text => $3 ) if $line =~ m{\A([0-9]{2}/[0-9]{2}/[0-9]{4}) - ([0-9]{2}:[0-9]{2}:[0-9]{2}): (.*)\z}s;
		return $class->new( text => $line );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Rcon::LogLine - One line of a server's live log

=head1 SYNOPSIS

	my $line = $log->next_line(5);
	say $line->date, ' ', $line->time, ' ', $line->text;

=head1 DESCRIPTION

A line of the log a server sends over UDP, from
L<Games::TF2::Server::Rcon::Log>: "L 12/04/2026 - 10:11:12: text" with
its date, time and text. Datagrams with C<sv_logsecret> are read too.

=head1 CONSTRUCTOR

=head2 parse

	my $line = Games::TF2::Server::Rcon::LogLine->parse($datagram);

The line of a log datagram, its bytes as received; undef for any other
datagram.

=head1 METHODS

=head2 date

C<MM/DD/YYYY>, or undef for a line without a timestamp.

=head2 time

C<HH:MM:SS>, or undef for a line without a timestamp.

=head2 text

The text after the timestamp, decoded from UTF-8, without the line break.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
