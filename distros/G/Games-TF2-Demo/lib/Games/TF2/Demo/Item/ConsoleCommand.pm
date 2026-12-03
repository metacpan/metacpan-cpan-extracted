package Games::TF2::Demo::Item::ConsoleCommand;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.01';

use Object::Pad 0.800;

use Games::TF2::Demo::Item;

class Games::TF2::Demo::Item::ConsoleCommand :does(Games::TF2::Demo::Item) :strict(params) {
	field $command :param :reader;
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Item::ConsoleCommand - A console command of the recording client

=head1 SYNOPSIS

	class My::Handler :does(Games::TF2::Demo::Handler) {
		method on_console_command ($command) {
			say $command->command;
		}
	}

=head1 DESCRIPTION

A console command the recording client ran (C<dem_consolecmd>); only
demos a client recorded have them. L<Games::TF2::Demo> makes one for each C<on_console_command> callback of
the C API and hands it to the C<on_console_command> method of the handler. Its
values are copies that stay valid.

=head1 METHODS

Those of L<Games::TF2::Demo::Item> (C<demo_tick>, C<server_tick>), and:

=head2 command

The command line, such as C<+attack>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
