package Games::TF2::Demo::Header;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::Header :strict(params) {
	field $stamp            :param :reader;
	field $demo_protocol    :param :reader;
	field $network_protocol :param :reader;
	field $server_name      :param :reader;
	field $client_name      :param :reader;
	field $map_name         :param :reader;
	field $game_directory   :param :reader;
	field $playback_time    :param :reader;
	field $playback_ticks   :param :reader;
	field $playback_frames  :param :reader;
	field $signon_length    :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Header - The header of a demo

=head1 SYNOPSIS

	my $header = Games::TF2::Demo->new( file => 'match.dem' )->header;
	printf "%s on %s, %.0f seconds\n", $header->client_name, $header->map_name, $header->playback_time;

=head1 DESCRIPTION

The fields of the demo's header (C<tfdemo_header> of the C API), read
when the demo is opened. The strings are character strings.

=head1 METHODS

	Method            Value
	----------------  ------------------------------------------------------
	stamp             "HL2DEMO"
	demo_protocol     the demo protocol version (3 for TF2)
	network_protocol  the network protocol version
	server_name       the server's name
	client_name       the recording client's name ("SourceTV Demo" for SourceTV)
	map_name          the map, such as "cp_process_f12"
	game_directory    "tf"
	playback_time     the length in seconds, a float
	playback_ticks    the length in ticks
	playback_frames   the number of frames
	signon_length     the length of the signon data in bytes

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
