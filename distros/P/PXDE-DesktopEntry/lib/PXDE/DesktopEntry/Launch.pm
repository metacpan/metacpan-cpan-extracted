package PXDE::DesktopEntry::Launch;
use v5.36;
use Carp qw(croak);
use Encode qw(encode FB_CROAK);
use I18N::Langinfo qw(langinfo CODESET);

sub start ($class, $entry, %option) {
    my $loop = delete($option{loop}) // croak 'launch requires loop => Linux::Event::Loop';
    my $terminal = delete $option{terminal};
    my $fallback = delete($option{exec_fallback}) // 0;
    my $encoding = delete($option{encoding}) // langinfo(CODESET);
    croak 'D-Bus activation is unsupported; explicitly set exec_fallback => 1 to use Exec'
        if $entry->dbus_activatable && !$fallback;
    croak 'Hidden entries cannot be launched' if $entry->hidden;
    my %argv_options;
    for my $key (qw(files urls action)) { $argv_options{$key} = delete $option{$key} if exists $option{$key} }
    my @argv = $entry->argv(%argv_options);
    if ($entry->terminal) {
        croak 'Terminal entry requires terminal => [program, arguments...]'
            unless ref($terminal) eq 'ARRAY' && @$terminal;
        unshift @argv, @$terminal;
    }
    # Decoded desktop metadata is character data; raw byte filenames stay bytes.
    my $bytes = sub ($value) {
        croak 'Launch arguments must be defined scalars without NUL' if !defined($value) || ref($value) || $value =~ /\0/;
        return utf8::is_utf8($value) ? encode($encoding, $value, FB_CROAK) : $value;
    };
    @argv = map { $bytes->($_) } @argv;
    croak 'Terminal executable must not be empty' unless length $argv[0];
    my %process;
    for my $key (qw(on_exit on_error stdin stdout stderr on_stdout on_stderr on_stdout_eof on_stderr_eof env)) {
        $process{$key} = delete $option{$key} if exists $option{$key};
    }
    croak 'Unknown launch options: ' . join(', ', sort keys %option) if %option;
    $process{on_exit} //= sub { };
    my $cwd = $entry->get('Path');
    $process{cwd} = $bytes->($cwd) if defined($cwd) && length($cwd);
    require Linux::Event;
    Linux::Event->VERSION('0.120');
    require Linux::Event::Kernel::Process;
    return Linux::Event::Kernel::Process->spawn(loop => $loop, command => \@argv, %process);
}
1;

__END__

=head1 NAME

PXDE::DesktopEntry::Launch - Start an app with Linux::Event

=head1 DESCRIPTION

This is an internal helper for L<PXDE::DesktopEntry>. Use its C<launch>
method instead of calling this class yourself. See
L<PXDE::DesktopEntry/START AN APP> for examples and options.

The methods in this helper may change. They are not part of the public API.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
