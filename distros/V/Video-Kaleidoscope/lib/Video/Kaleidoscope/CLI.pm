package Video::Kaleidoscope::CLI;

use 5.010;
use strict;
use warnings;

use Video::Kaleidoscope ();

our $VERSION = '0.01';

1;

__END__

=head1 NAME

Video::Kaleidoscope::CLI - the kaleidoscope program as a function

=head1 VERSION

Version 0.01

=head1 SYNOPSIS

    use Video::Kaleidoscope::CLI;

    my $code = Video::Kaleidoscope::CLI::run(
        '--seed', 'tulip', '--out', 'tulip.mp4',
        '--size', '240', '--seconds', '2', '--no-play',
        'ff0044', 'ffd400', '0b3d91',
    );

=head1 DESCRIPTION

The program L<kaleidoscope> is this one function, called with the
program's arguments. It is here so that another program can do what
C<kaleidoscope> does with a list of arguments of its own.

=head1 FUNCTIONS

=head2 run

    exit Video::Kaleidoscope::CLI::run(@ARGV);

Does what the program does with these arguments, and gives the code the
program exits with: 0 where it was done, 1 where it was refused, 2 where
the arguments were wrong, and 130 where it was stopped with Control-C.

It prints what the program prints, on standard output and on standard
error, and it never dies. Every option is in L<kaleidoscope>.

=head1 SEE ALSO

L<kaleidoscope>, L<Video::Kaleidoscope>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
