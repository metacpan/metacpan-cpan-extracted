# NAME

Atomic::Pipe::XS - Optional XS backend for Atomic::Pipe.

# DESCRIPTION

When this distribution is installed, [Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe) loads it and uses C
versions of its busiest methods: `write_message()`, `write_burst()`,
`flush()`, `read_message()`, and `get_line_burst_or_data()`. Nothing about
the API or the bytes on the pipe changes. Reading and writing small messages
is several times faster.

`read_message(debug => 1)` still uses the pure-Perl code.

The backend is not used on Windows, or when the `ATOMIC_PIPE_NO_XS`
environment variable is true. `Atomic::Pipe->BACKEND` returns `'XS'` or
`'PP'` to say which is in use.

# SYNOPSIS

There is nothing to call. Install it and [Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe) uses it.

    use Atomic::Pipe;
    print Atomic::Pipe->BACKEND, "\n";    # XS

# BENCHMARKS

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

# SOURCE

The source code repository for Atomic-Pipe can be found at
[https://github.com/exodist/Atomic-Pipe](https://github.com/exodist/Atomic-Pipe).

# MAINTAINERS

- Chad Granum <exodist7@gmail.com>

# AUTHORS

- Chad Granum <exodist7@gmail.com>

# COPYRIGHT

Copyright Chad Granum <exodist7@gmail.com>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See [https://dev.perl.org/licenses/](https://dev.perl.org/licenses/)
