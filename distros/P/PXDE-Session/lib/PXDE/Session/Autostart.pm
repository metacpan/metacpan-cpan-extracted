package PXDE::Session::Autostart;
use v5.36;
use File::Spec;
use Encode qw(encode FB_CROAK);
use I18N::Langinfo qw(langinfo CODESET);
use POSIX qw(SIGINT SIGTERM);
use PXDE::DesktopEntry 0.001;
use Linux::Event::Kernel::Process 0.121;

sub _absolute ($p) {
    defined($p) && length($p) && File::Spec->file_name_is_absolute($p);
}

sub directories {
    my $home = $ENV{XDG_CONFIG_HOME};
    $home = File::Spec->catdir($ENV{HOME}, '.config')
        if !_absolute($home) && _absolute($ENV{HOME});
    my @base = (_absolute($home) ? $home : (),
        grep { _absolute($_) } split /:/, ($ENV{XDG_CONFIG_DIRS} || '/etc/xdg'));
    my %seen;
    return map { File::Spec->catdir($_, 'autostart') } grep { !$seen{$_}++ } @base;
}

sub _executable ($name) {
    return 0 unless defined($name) && length($name);
    return -f $name && -x $name if _absolute($name);
    return 0 if $name =~ m{/};
    for my $dir (split /:/, ($ENV{PATH} // ''), -1) {
        my $file = File::Spec->catfile(length($dir) ? $dir : '.', $name);
        return 1 if -f $file && -x $file;
    }
    return 0;
}

sub entries ($class) {
    my (%seen, %entries);
    for my $dir (directories()) {
        next unless -d $dir;
        unless (opendir my $dh, $dir) {
            warn "Cannot read autostart directory $dir: $!\n";
            next;
        } else {
            my @names = sort grep { /\.desktop\z/ && !/^\./ } readdir $dh;
            closedir $dh;
            for my $name (@names) {
                my $file = File::Spec->catfile($dir, $name);
                # A higher-priority file masks lower copies even if invalid.
                next if -d $file || $seen{$name}++;
                unless (-f $file && -s $file <= 1_048_576) {
                    warn "Skipping unreadable or oversized autostart file $file\n";
                    next;
                }
                my $entry = eval { PXDE::DesktopEntry->new(file => $file) };
                unless ($entry && $entry->valid) {
                    warn "Invalid autostart file $file: " . ($entry ? join('; ', $entry->errors) : $@) . "\n";
                    next;
                }
                next if $entry->hidden || ($entry->type // '') ne 'Application';
                my $only = $entry->get('OnlyShowIn');
                my $not = $entry->get('NotShowIn');
                if (defined($only) && defined($not)) {
                    warn "Skipping autostart file with both OnlyShowIn and NotShowIn: $file\n";
                    next;
                }
                next if defined($only) && !grep { $_ eq 'PXDE' } @$only;
                next if defined($not) && grep { $_ eq 'PXDE' } @$not;
                my $try = $entry->get('TryExec');
                next if defined($try) && !_executable($try);
                $entries{$name} = $entry;
            }
        }
    }
    return map { [$_, $entries{$_}] } sort keys %entries;
}

sub spawn ($class, $entry, %args) {
    my @argv = $entry->argv; # Exec fallback; no D-Bus activation yet.
    unshift @argv, @{$args{terminal}} if $entry->terminal;
    my $encoding = langinfo(CODESET);
    my $bytes = sub ($v) {
        return utf8::is_utf8($v) ? encode($encoding, $v, FB_CROAK) : $v;
    };
    @argv = map { $bytes->($_) } @argv;
    my $cwd = $entry->get('Path');
    my %env = (%ENV, XDG_CURRENT_DESKTOP => 'PXDE');
    return Linux::Event::Kernel::Process->spawn(
        loop => $args{loop}, command => \@argv,
        (defined($cwd) && length($cwd) ? (cwd => $bytes->($cwd)) : ()),
        env => \%env, stdin => 'null', stdout => 'null', stderr => 'null',
        unblock_signals => [SIGINT, SIGTERM], on_exit => $args{on_exit},
    );
}

1;
__END__

=head1 NAME

PXDE::Session::Autostart - Find and start XDG login programs

=head1 DESCRIPTION

Internal helper for PXDE::Session. It reads the autostart folders in XDG
config order. A file in a higher priority folder replaces a file with the
same name in a lower one. Hidden entries, desktop filters and TryExec
control whether an app starts. NoDisplay affects menus, not autostart.

The helper uses PXDE::DesktopEntry to read the files and build command
arguments. It runs programs without adding a shell. Programs get
XDG_CURRENT_DESKTOP=PXDE. D-Bus activation uses Exec if available.
Vendor-specific settings and removable-media autorun are not supported.

=cut
