package XS::Logger;
$XS::Logger::VERSION = '0.006';
use strict;
use warnings;

# ABSTRACT: a basic logger implemented in XS

use XSLoader ();
use Exporter ();

our @ISA         = qw(Exporter);
our @EXPORT_OK   = qw(DEBUG_LOG_LEVEL INFO_LOG_LEVEL WARN_LOG_LEVEL ERROR_LOG_LEVEL FATAL_LOG_LEVEL DISABLE_LOG_LEVEL);
our %EXPORT_TAGS = ( all => [@EXPORT_OK] );

XSLoader::load(__PACKAGE__);

# a logger owns a C struct and an open file: Storable refuses it (a thread's copy holds no logger)
sub STORABLE_freeze {
    require Carp;
    Carp::croak('XS::Logger objects cannot be serialised or cloned');
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

XS::Logger - a basic logger implemented in XS

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use XS::Logger;

    # simple mode

    $XS::Logger::PATH_FILE = "/var/log/xslogger.log"; # default file path

    XS::Logger::info(  "something to log" );
    XS::Logger::warn(  "something to warn" );
    XS::Logger::error( "your error message: %d", 404 );

    XS::Logger::die(   "something to log & die" );
    XS::Logger::panic( "something to log & panic" );
    XS::Logger::fatal( "something to log & fatal" );
    XS::Logger::debug( "something to debug" );

    # object oriented mode

    my $log = XS::Logger->new( { color => 1, path => q{/var/log/xslogger.log} } );

    $log->info(); # one empty line
    $log->info( "something to log" );
    $log->info( "a number %d", 42 );
    $log->info( "a string '%s'", "banana" );

    $log->warn( ... );
    $log->error( ... );
    $log->die( ... );
    $log->panic( ... );
    $log->fatal( ... );
    $log->debug( ... );

=head1 DESCRIPTION

XS::Logger provides a light and friendly logger for your application.

=head1 NAME

XS::Logger - basic logger using XS

=for HTML <p><img src="https://travis-ci.org/atoomic/XS-Logger.svg?branch=released" width="81" height="18" alt="Travis CI" /></p>

=head1 Usage

Every log method takes an optional message. A single argument is logged
as it is, so a C<%> in it is plain text. With more arguments the first one is a
format, expanded with Perl's C<sprintf> rules over the arguments that follow:
keep that format a constant, never text built from external input. A C<*>
width or precision is taken from the arguments, so an argument can also make a
line as long as it asks for.

A format holding a C<%n> conversion croaks, usually with
C<Invalid log format: %n is not supported>: logging never writes into an
argument. A single argument is not a format, so a C<%n> in it is
logged as it is.

=head1 Control characters

Each call writes exactly one line. Control characters in the message and in
the program name (C<$0>) are escaped before it is written: a newline becomes C<\n>, a carriage return
C<\r>, and any other byte below C<0x20> or C<0x7f> becomes C<\xNN> (for
example C<\x1b> for ESC). A C1 control becomes C<\xNN> too: the characters
U+0080 to U+009F when the text is valid UTF-8, the bytes C<0x80> to C<0x9f>
otherwise. A tab is kept. One trailing newline in the message
is dropped, since the logger ends the line itself. Text from outside the
program therefore cannot forge log lines or send terminal escape sequences.

=head1 Log file

The log file is opened in append mode. A path whose last component is a
symbolic link is refused (the call croaks with C<Failed to open file>), and a
file the logger creates gets mode C<0640> before the umask. A path holding a
NUL byte croaks with C<invalid logfile path: contains NUL>.

=head1 Objects

A logger object owns a C structure and an open file handle. It cannot be
serialised or deep-copied: C<Storable>'s C<freeze>, C<nstore> and C<dclone>
croak with C<XS::Logger objects cannot be serialised or cloned>. A new
thread gets no usable copy of a logger: a method called on the thread's copy
croaks C<not an XS::Logger object>. Create a logger inside the thread instead.
A method called on anything that C<new> did not build croaks with
C<not an XS::Logger object>.

=head1 Log Levels

By default all logs message are displayed but you can limit the number of informations logged
by setting a log level.

For example: setting a log level = INFO_LOG_LEVEL, will disable all the 'debug' informations preserving
all other loggged events.

Setting the level can be done at construction time or run time

    use XS::Logger qw{:all}; # import all log levels

    my $log = XS::Logger->new( {
                                  level  => DEBUG_LOG_LEVEL
                                       # or INFO_LOG_LEVEL
                                       # or WARN_LOG_LEVEL
                                       # or ERROR_LOG_LEVEL
                                       # or FATAL_LOG_LEVEL
                                       # or DISABLE_LOG_LEVEL
                                  color  => 1,
                                  path   => q{/var/log/xslogger.log},
                                  quiet  => 1, # default value=0, disable messages on stderr in addition to the log itself
                               } );

     $log->get_level() == XS::Logger::INFO_LOG_LEVEL or ...;

     $log->set_level( XS::Logger::WARN_LOG_LEVEL() ); # only warnings, error and fatal events are logged

=head1 Notice

This is a very early development stage and some behavior might change before the release of a more stable build.

=head1 LICENSE

This software is copyright (c) 2018 by Nicolas R.

This is free software; you can redistribute it and/or modify it under the same terms as the Perl 5 programming language system itself.

=head1 DISCLAIMER OF WARRANTY

BECAUSE THIS SOFTWARE IS LICENSED FREE OF CHARGE, THERE IS NO WARRANTY FOR THE SOFTWARE, TO THE EXTENT PERMITTED BY APPLICABLE LAW. EXCEPT WHEN OTHERWISE STATED IN WRITING THE COPYRIGHT HOLDERS AND/OR OTHER PARTIES PROVIDE THE SOFTWARE "AS IS" WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE. THE ENTIRE RISK AS TO THE QUALITY AND PERFORMANCE OF THE SOFTWARE IS WITH YOU. SHOULD THE SOFTWARE PROVE DEFECTIVE, YOU ASSUME THE COST OF ALL NECESSARY SERVICING, REPAIR, OR CORRECTION.

IN NO EVENT UNLESS REQUIRED BY APPLICABLE LAW OR AGREED TO IN WRITING WILL ANY COPYRIGHT HOLDER, OR ANY OTHER PARTY WHO MAY MODIFY AND/OR REDISTRIBUTE THE SOFTWARE AS PERMITTED BY THE ABOVE LICENCE, BE LIABLE TO YOU FOR DAMAGES, INCLUDING ANY GENERAL, SPECIAL, INCIDENTAL, OR CONSEQUENTIAL DAMAGES ARISING OUT OF THE USE OR INABILITY TO USE THE SOFTWARE (INCLUDING BUT NOT LIMITED TO LOSS OF DATA OR DATA BEING RENDERED INACCURATE OR LOSSES SUSTAINED BY YOU OR THIRD PARTIES OR A FAILURE OF THE SOFTWARE TO OPERATE WITH ANY OTHER SOFTWARE), EVEN IF SUCH HOLDER OR OTHER PARTY HAS BEEN ADVISED OF THE POSSIBILITY OF SUCH DAMAGES.

=head1 AUTHOR

Nicolas R <atoomic@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2018 by Nicolas R.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
