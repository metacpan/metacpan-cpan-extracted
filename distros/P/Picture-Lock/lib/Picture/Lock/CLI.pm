package Picture::Lock::CLI;

use 5.010;
use strict;
use warnings;

our $VERSION = '0.02';

use Picture::Lock ();

1;

__END__

=head1 NAME

Picture::Lock::CLI - the piclock command, for a program to run

=head1 VERSION

Version 0.02

=head1 SYNOPSIS

    use Picture::Lock::CLI;

    exit Picture::Lock::CLI->run(@ARGV);

    my $status = Picture::Lock::CLI->run('lock', 'Accounts', '--image', 'harbour.jpg');
    my $status = Picture::Lock::CLI->run('unlock', 'Accounts.plock', '--image', 'harbour.jpg');

=head1 DESCRIPTION

Everything the L<piclock> command does, given a command line as a list. A
program that wants what the command does, with its messages and its exit
status, calls this and does not start another process to get it.

It reads the standard input of the program it is called in and writes to that
program's standard output and standard error, as the command does. Where
clicks are not on the command line or on standard input it asks for them in
the terminal, with L<Picture::Lock::Picker>, and it asks for a passphrase
there too, with nothing shown.

A program that wants to lock and unlock without any of that calls
L<Picture::Lock> itself.

=head1 METHODS

=head2 run

    my $status = Picture::Lock::CLI->run(@words);

Runs one command. The words are what would follow C<piclock> on a command
line, the verb first. It returns the status the command would end with, and
does not end the program: 0 when it is done, 1 when what was offered does not
open the file, 2 when the file is damaged, 3 when it refused and made
nothing, 4 for a command line that is wrong and 5 when the machine could not
give it a file, memory or random bytes. L<piclock> has each in full.

Every click and every passphrase it was given or asked for is wiped before
it returns.

=head2 usage

    print Picture::Lock::CLI->usage;

The text that C<piclock --help> prints.

=head1 SEE ALSO

L<piclock>, L<Picture::Lock>, L<Picture::Lock::Picker>

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
