package Atomic::Pipe::XS;
use strict;
use warnings;

our $VERSION = '0.002';

# Atomic::Pipe only uses this backend when the numbers match. Bump it when the
# methods or object fields the two share change.
our $ABI_VERSION = 2;

require XSLoader;
XSLoader::load('Atomic::Pipe::XS', $VERSION);

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Atomic::Pipe::XS - Optional XS backend for Atomic::Pipe.

=head1 DESCRIPTION

When this distribution is installed, L<Atomic::Pipe> loads it and uses C
versions of its busiest methods: C<write_message()>, C<write_burst()>,
C<flush()>, C<read_message()>, and C<get_line_burst_or_data()>. Nothing about
the API or the bytes on the pipe changes. Reading and writing small messages
is several times faster.

C<< read_message(debug => 1) >> still uses the pure-Perl code.

The backend is not used on Windows, or when the C<ATOMIC_PIPE_NO_XS>
environment variable is true. C<< Atomic::Pipe->BACKEND >> returns C<'XS'> or
C<'PP'> to say which is in use.

=head1 SYNOPSIS

There is nothing to call. Install it and L<Atomic::Pipe> uses it.

    use Atomic::Pipe;
    print Atomic::Pipe->BACKEND, "\n";    # XS

=head1 BENCHMARKS

These numbers come from one writer process and one reader on Linux, perl
5.44, with a 64 KB pipe. Each number is the median of three runs.

    Operation             Pure Perl         XS                Speedup
    message, 100 bytes    444,000/s         3,410,000/s       7.7x
    message, 16 KB        141,000/s         384,000/s         2.7x
    message, 1.6 MB       1,210/s           4,480/s           3.7x
    mixed, 100 B message  441,000/s         3,380,000/s       7.7x
    mixed, 100 B burst    480,000/s         4,400,000/s       9.2x
    mixed, 80 B line      2,100,000/s       5,780,000/s       2.7x

Messages of a few hundred bytes gain the most, because the pure-Perl cost
per message is mostly fixed overhead. Large messages are limited by copying
and by the pipe itself.

=head1 SOURCE

The source code repository for Atomic-Pipe can be found at
L<https://github.com/exodist/Atomic-Pipe>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
