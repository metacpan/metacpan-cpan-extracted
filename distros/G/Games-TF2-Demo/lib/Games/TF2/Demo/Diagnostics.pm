package Games::TF2::Demo::Diagnostics;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::Diagnostics :strict(params) {
	field $older_frame_deltas        :param :reader;
	field $unknown_snapshot_tables   :param :reader;
	field $undecodable_user_messages :param :reader;
	field $dropped_sound_messages    :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Diagnostics - What a demo had that the engine tolerates

=head1 SYNOPSIS

	my $diagnostics = $demo->diagnostics;
	warn 'dropped sounds: ', $diagnostics->dropped_sound_messages, "\n" if $diagnostics->dropped_sound_messages;

=head1 DESCRIPTION

The counters of things the parser met that the engine tolerates and
that did not stop it, so far (C<tfdemo_diagnostics> of the C API), read
by L<Games::TF2::Demo/diagnostics>. It is a copy.

=head1 METHODS

=head2 older_frame_deltas

Entity deltas against an older frame than the last one (client demos).

=head2 unknown_snapshot_tables

C<dem_stringtables> snapshots of tables no message created.

=head2 undecodable_user_messages

User messages whose data did not fit the layout of their name; they were passed on undecoded.

=head2 dropped_sound_messages

C<svc_Sounds> messages whose sounds did not fill them; they were dropped.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
