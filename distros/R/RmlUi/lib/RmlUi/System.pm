package RmlUi::System;

use strict;
use warnings;

our $VERSION = '0.06';

1;

__END__

=head1 NAME

RmlUi::System - Optional host system services for RmlUi

=head1 SYNOPSIS

    package MySystem;
    use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

    sub new { bless { start => clock_gettime(CLOCK_MONOTONIC) }, shift }
    sub get_elapsed_time { clock_gettime(CLOCK_MONOTONIC) - $_[0]{start} }
    sub log_message {
        my ($self, $level, $message) = @_;
        warn "RmlUi [$level]: $message\n";
    }

    package main;
    use RmlUi;
    RmlUi::initialize(system => MySystem->new);

=head1 DESCRIPTION

A system object lets your application provide services such as a clock,
a clipboard, or a mouse cursor. It can be any Perl object with one or
more of the methods below. RmlUi uses its normal defaults for missing
methods. Pass both C<system> and C<renderer> to C<initialize> if you
want to supply both services.

RmlUi keeps the object alive until shutdown. All callbacks run on the
owning thread. Do not call RmlUi from these callbacks.

=head1 OPTIONAL METHODS

=head2 get_elapsed_time()

Return the number of seconds since your application clock started.
The value must be finite and at least zero. Use a monotonic clock,
which does not jump when the system time changes. RmlUi keeps the
previous value if your clock moves backward.

=head2 translate_string($input)

Return a translated string, or undef for the native default.
The default returns the input unchanged.

=head2 join_path($document_path, $path)

Resolve a resource path relative to the referring document or
stylesheet. Return the resolved string, or undef for RmlUi's default.

=head2 log_message($level, $message)

Handle a native log message. Levels are 0 (always), 1 (error),
2 (assert), 3 (warning), 4 (info), and 5 (debug).
The return value is ignored; execution continues.

=head2 set_mouse_cursor($name)

Set the host cursor corresponding to the supplied RmlUi cursor name.

=head2 set_clipboard_text($text)

Copy Unicode text into the host clipboard.

=head2 get_clipboard_text()

Return Unicode clipboard text (an empty string for an empty clipboard),
or undef to fall back to the native in-process clipboard.
Implement both clipboard methods together for a real system clipboard.

=head2 activate_keyboard($x, $y, $line_height)

Show a virtual keyboard if appropriate. The caret position and line
height are in window pixels.

=head2 deactivate_keyboard()

Hide the virtual keyboard.

=head1 ERRORS

Callback exceptions are captured and rethrown after the enclosing
native operation returns. Remaining system callbacks normally use
native defaults until the exception is delivered; keyboard
deactivation still runs during teardown. Native operations may have
completed before an exception is reported. Explicit shutdown retains
the object until native cleanup completes and rethrows any callback
exception afterwards. END-time cleanup cannot propagate exceptions.

=cut
