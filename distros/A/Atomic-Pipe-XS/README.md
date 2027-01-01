# NAME

Atomic::Pipe::XS - Optional XS backend for Atomic::Pipe.

# DESCRIPTION

This distribution makes [Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe) several times faster at reading and
writing small messages. When it is installed, Atomic::Pipe loads it and uses C
versions of its busiest methods: `write_message()`, `write_burst()`,
`fill_buffer()`, `read_message()`, and `get_line_burst_or_data()`. Nothing
about the API or the bytes on the pipe changes.

["XS ENHANCEMENTS" in Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe#XS-ENHANCEMENTS) lists the cases where Atomic::Pipe uses its
pure-Perl code instead. `read_message(debug => 1)` always uses the pure-Perl code, and so does output that waits in the queue of a
non-blocking writer.

# SYNOPSIS

There is nothing to call. Install it and [Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe) uses it.

    use Atomic::Pipe;
    print Atomic::Pipe->BACKEND, "\n";    # XS

# BENCHMARKS

["XS ENHANCEMENTS" in Atomic::Pipe](https://metacpan.org/pod/Atomic%3A%3APipe#XS-ENHANCEMENTS) compares the speed of the pure-Perl code and
the XS code. Messages of a few hundred bytes gain the most, because the
pure-Perl cost per message is mostly fixed overhead. Large messages are limited
by copying and by the pipe itself.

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
