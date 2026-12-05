package Games::TF2::Demo::Summary::Pause;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Demo::Summary::Pause :strict(params) {
	field $from :param :reader;
	field $to   :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Summary::Pause - A pause of the match summary

=head1 SYNOPSIS

	say 'paused from ', $_->from, ' to ', $_->to foreach $demo->summary->pauses;

=head1 DESCRIPTION

A pause of the match in demo ticks (C<tfdemo_pause_info> of the C API).

=head1 METHODS

=head2 from

The demo tick it started.

=head2 to

The demo tick it ended.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
