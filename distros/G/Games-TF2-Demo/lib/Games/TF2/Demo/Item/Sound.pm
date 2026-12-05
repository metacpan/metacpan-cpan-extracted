package Games::TF2::Demo::Item::Sound;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::Sound :does(Games::TF2::Demo::Item) :strict(params) {
	field $entity_index   :param :reader;
	field $sound_index    :param :reader;
	field $name           :param :reader;
	field $flags          :param :reader;
	field $channel        :param :reader;
	field $volume         :param :reader;
	field $sound_level    :param :reader;
	field $pitch          :param :reader;
	field $delay          :param :reader;
	field $origin         :param :reader;
	field $speaker_entity :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::Sound - A sound of a demo

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_sound ($sound) {
			say $sound->name, ' at ', $sound->origin;
		}
	}

=head1 DESCRIPTION

A sound of C<svc_Sounds>. L<Games::TF2::Demo> makes one for each C<on_sound> callback of
the C API and hands it to the C<on_sound> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 entity_index

The entity the sound plays on.

=head2 sound_index

Its index in the C<soundprecache> string table.

=head2 name

That entry, C<""> when unknown.

=head2 flags

The C<SND_*> flags; exactly 4 (C<SND_STOP>) stops the sound.

=head2 channel

The channel.

=head2 volume

The volume.

=head2 sound_level

The sound level.

=head2 pitch

The pitch.

=head2 delay

The delay in seconds.

=head2 origin

Where it plays, a L<Games::TF2::Demo::Vector>.

=head2 speaker_entity

The speaker entity.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
