package PXDE::DesktopEntry;
use v5.36;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use File::Spec ();
use PXDE::DesktopEntry::Exec ();
our $VERSION = '0.001';

my %boolean = map { $_ => 1 } qw(Hidden NoDisplay Terminal DBusActivatable StartupNotify PrefersNonDefaultGPU SingleMainWindow);
my %list = map { $_ => 1 } qw(OnlyShowIn NotShowIn Actions MimeType Categories Implements Keywords);
my %localized = map { $_ => 1 } qw(Name GenericName Comment Icon Keywords);
my %string = map { $_ => 1 } qw(Type Version Name GenericName Comment Icon TryExec Exec Path StartupWMClass URL);
my %escape = (s => ' ', n => "\n", t => "\t", r => "\r", '\\' => '\\', ';' => ';');

sub new ($class, %option) {
    my $file = delete $option{file};
    my $text = delete $option{text};
    my $locale = delete $option{locale};
    croak 'Unknown constructor options: ' . join(', ', sort keys %option) if %option;
    croak 'Supply exactly one of file or text' if defined($file) == defined($text);
    if (defined $file) {
        croak 'file must be a path without NUL' if ref($file) || $file =~ /\0/ || $file eq '';
        $file = File::Spec->rel2abs($file);
        open my $fh, '<:raw', $file or croak "Cannot read $file: $!";
        local $/;
        $text = <$fh>;
        close $fh or croak "Cannot close $file: $!";
    }
    croak 'text must be a scalar' if ref $text;
    my $self = bless { file => $file, locale => $locale, raw => {}, values => {}, issues => {}, commands => {} }, $class;
    # Comments are uninterpreted bytes under section 3.1, even when their
    # bytes are not UTF-8. Keep their line breaks for diagnostic positions.
    $text =~ s/^#[^\n]*//mg;
    if (!utf8::is_utf8($text)) {
        eval { $text = decode('UTF-8', $text, FB_CROAK); 1 } or do {
            $self->_error('', 'Invalid UTF-8');
            return $self;
        };
    }
    $self->_parse($text);
    $self->_validate;
    return $self;
}
sub _error ($self, $group, $message) { push @{ $self->{issues}{$group} }, $message; return }
sub _decode ($raw, $is_list = 0) {
    my @values;
    my $value = '';
    my @chars = split //, $raw;
    while (@chars) {
        my $char = shift @chars;
        if ($char eq '\\') {
            croak 'Trailing backslash' unless @chars;
            my $next = shift @chars;
            croak "Unknown escape \\$next" unless exists($escape{$next}) && ($is_list || $next ne ';');
            $value .= $escape{$next};
        }
        elsif ($char eq ';' && $is_list) { push @values, $value; $value = '' }
        else { $value .= $char }
    }
    return $value unless $is_list;
    push @values, $value if length($value);
    return \@values;
}
sub _parse ($self, $text) {
    my ($group, $line_number) = ('', 0);
    for my $line (split /\n/, $text, -1) {
        ++$line_number;
        $line =~ s/\r\z//; # tolerate CRLF files
        next if $line =~ /\A(?:#|[ \t]*\z)/;
        if ($line =~ /\A\[([\x20-\x5a\x5c\x5e-\x7e]+)\]\z/) {
            $group = $1;
            $self->_error('', "Line $line_number: Desktop Entry must be the first group")
                if !keys(%{ $self->{raw} }) && $group ne 'Desktop Entry';
            $self->_error('', "Line $line_number: duplicate group $group") if exists $self->{raw}{$group};
            $self->{raw}{$group} //= {};
            next;
        }
        if (!$group || $line !~ /\A([A-Za-z0-9-]+(?:\[[A-Za-z0-9_.@-]+\])?)[ \t]*=[ \t]*(.*)\z/) {
            $self->_error('', "Line $line_number: malformed entry");
            next;
        }
        my ($key, $raw) = ($1, $2);
        if (exists $self->{raw}{$group}{$key}) {
            $self->_error($group, "Line $line_number: duplicate key $key");
            next;
        }
        $self->{raw}{$group}{$key} = $raw;
        my ($base) = $key =~ /\A([^\[]+)/;
        next unless $boolean{$base} || $list{$base} || $string{$base};
        my $ok = eval {
            croak 'Localized variant is not allowed' if $key ne $base && !$localized{$base};
            croak 'Literal control character' if $raw =~ /[\x00-\x1f\x7f]/;
            croak 'Non-ASCII string value' if !$localized{$base} && $raw =~ /[^\x00-\x7f]/;
            my $value;
            if ($boolean{$base}) {
                croak 'Boolean must be true or false' unless $raw eq 'true' || $raw eq 'false';
                $value = $raw eq 'true' ? 1 : 0;
            }
            else { $value = _decode($raw, $list{$base}) }
            $self->{values}{$group}{$key} = $value;
            1;
        };
        $self->_error($group, "Line $line_number ($key): $@") unless $ok;
    }
}
sub _validate ($self) {
    my $main = 'Desktop Entry';
    if (!exists $self->{raw}{$main}) { $self->_error('', 'Missing Desktop Entry group'); return }
    for my $group (sort keys %{ $self->{raw} }) {
        for my $key (sort keys %{ $self->{raw}{$group} }) {
            if ($key =~ /\A(.+)\[.+\]\z/ && !exists $self->{raw}{$group}{$1}) {
                $self->_error($group, "Localized $key requires an unlocalized key");
            }
        }
    }
    # Hidden tombstones are sufficient to mask a lower-priority application.
    unless ($self->hidden) {
        $self->_error($main, 'Missing Type') unless length($self->type // '');
        $self->_error($main, 'Missing Name') unless length($self->get('Name', locale => 'C') // '');
        my $type = $self->type // '';
        $self->_error($main, "Unknown Type $type") if $type && $type !~ /\A(?:Application|Link|Directory)\z/;
        $self->_error($main, 'Missing URL') if $type eq 'Link' && !length($self->get('URL') // '');
        $self->_error($main, 'Missing Exec') if $type eq 'Application' && !$self->dbus_activatable && !length($self->get('Exec') // '');
    }
    my %only = map { $_ => 1 } $self->list('OnlyShowIn');
    $self->_error($main, 'Desktop appears in both OnlyShowIn and NotShowIn') if grep { $only{$_} } $self->list('NotShowIn');
    for my $group ($main, map { "Desktop Action $_" } $self->list('Actions')) {
        next unless exists $self->{raw}{$group};
        if ($group ne $main) {
            $self->_error($group, 'Missing action Name') unless length($self->get('Name', group => $group, locale => 'C') // '');
            $self->_error($group, 'Missing action Exec') unless $self->dbus_activatable || length($self->get('Exec', group => $group) // '');
        }
        my $exec = $self->get('Exec', group => $group);
        next unless defined $exec;
        eval { $self->{commands}{$group} = PXDE::DesktopEntry::Exec->compile($exec); 1 }
            or $self->_error($group, "Invalid Exec: $@");
    }
}
sub id ($self) { $self->{id} }
sub file ($self) { $self->{file} }
sub groups ($self) { sort keys %{ $self->{raw} } }
sub keys ($self, $group = 'Desktop Entry') { sort keys %{ $self->{raw}{$group} // {} } }
sub raw ($self, $key, $group = 'Desktop Entry') { ($self->{raw}{$group} // {})->{$key} }
sub errors ($self) { map { @{ $self->{issues}{$_} // [] } } ('', 'Desktop Entry') }
sub diagnostics ($self) { map { @{ $self->{issues}{$_} } } sort CORE::keys %{ $self->{issues} } }
sub valid ($self) { !scalar($self->errors) }
sub _locale_keys ($locale) {
    $locale =~ s/\.[^@]*//;
    return () if $locale eq 'C' || $locale eq 'POSIX';
    my ($lang, $country, $modifier) = $locale =~ /\A([^_@]+)(?:_([^@]+))?(?:@(.+))?\z/;
    return () unless defined $lang;
    return (
        (defined($country) && defined($modifier) ? "$lang\_$country\@$modifier" : ()),
        (defined($country) ? "$lang\_$country" : ()),
        (defined($modifier) ? "$lang\@$modifier" : ()), $lang,
    );
}
sub get ($self, $key, %option) {
    my $group = delete($option{group}) // 'Desktop Entry';
    my $locale = delete($option{locale}) // $self->{locale}
        // ($ENV{LC_ALL} || $ENV{LC_MESSAGES} || $ENV{LANG} || 'C');
    croak 'Unknown get options' if %option;
    my $values = $self->{values}{$group} // {};
    my $selected = $key;
    if ($localized{$key}) {
        for my $loc (_locale_keys($locale)) {
            if (exists $values->{"$key\[$loc\]"}) { $selected = "$key\[$loc\]"; last }
        }
    }
    my $value = $values->{$selected};
    return [@$value] if ref($value) eq 'ARRAY';
    return $value if exists $values->{$selected};
    return $self->raw($selected, $group) unless $string{$key} || $list{$key} || $boolean{$key};
    return undef;
}
sub list ($self, $key, %option) { my $v = $self->get($key, %option); return ref($v) eq 'ARRAY' ? @$v : () }
sub name ($self) { $self->get('Name') }
sub generic_name ($self) { $self->get('GenericName') }
sub comment ($self) { $self->get('Comment') }
sub icon ($self) { $self->get('Icon') }
sub type ($self) { $self->get('Type') }
sub hidden ($self) { $self->get('Hidden') // 0 }
sub no_display ($self) { $self->get('NoDisplay') // 0 }
sub terminal ($self) { $self->get('Terminal') // 0 }
sub dbus_activatable ($self) { $self->get('DBusActivatable') // 0 }
sub categories ($self) { $self->list('Categories') }
sub keywords ($self) { $self->list('Keywords') }
sub actions ($self) {
    return () unless ($self->type // '') eq 'Application';
    my %seen;
    return grep {
        /\A[A-Za-z0-9-]+\z/ && !$seen{$_}++ && exists($self->{raw}{"Desktop Action $_"})
            && !@{ $self->{issues}{"Desktop Action $_"} // [] }
    } $self->list('Actions');
}
sub action_name ($self, $id) { $self->get('Name', group => "Desktop Action $id") }
sub action_icon ($self, $id) { $self->get('Icon', group => "Desktop Action $id") }
sub argv ($self, %option) {
    croak 'Invalid desktop entry: ' . join('; ', $self->errors) unless $self->valid;
    croak 'Only Application entries have argv' unless ($self->type // '') eq 'Application';
    my $action = delete $option{action};
    croak 'Unknown argv options: ' . join(', ', sort grep { $_ ne 'files' && $_ ne 'urls' } CORE::keys %option)
        if grep { $_ ne 'files' && $_ ne 'urls' } CORE::keys %option;
    my $group = 'Desktop Entry';
    if (defined $action) {
        croak "Unknown or invalid action $action" unless grep { $_ eq $action } $self->actions;
        $group = "Desktop Action $action";
    }
    my $command = $self->{commands}{$group} // croak 'No usable Exec (D-Bus activation may be required)';
    return $command->expand(%option, name => $self->name, icon => $self->icon, file => $self->file);
}
sub launch ($self, %option) {
    require PXDE::DesktopEntry::Launch;
    return PXDE::DesktopEntry::Launch->start($self, %option);
}
1;

__END__

=head1 NAME

PXDE::DesktopEntry - Read desktop files and start Linux apps

=head1 SYNOPSIS

    use v5.36;
    use PXDE::DesktopEntry;

    my $entry = PXDE::DesktopEntry->new(
        file => '/usr/share/applications/example.desktop',
    );
    die join("\n", $entry->errors) unless $entry->valid;

    say $entry->name;
    say $entry->icon // 'No icon';
    my @argv = $entry->argv(files => ['/home/me/report.txt']);

=head1 DESCRIPTION

A desktop file holds an app's name, icon name, and start command. This module
reads those files and builds argument lists from their C<Exec> fields.
It can also start apps with L<Linux::Event>.

You need Linux and Perl 5.36 or newer. Reading files uses only Perl core
modules. Starting apps needs Linux::Event 0.120 or newer. No GUI toolkit
is needed. The module does not change desktop files.

=head1 READ A FILE

=head2 new

    my $entry = PXDE::DesktopEntry->new(file => '/path/app.desktop');
    my $entry = PXDE::DesktopEntry->new(text => $text, locale => 'fr_FR');

Use C<file> or C<text>, not both. A file is read as UTF-8. Text may be UTF-8
bytes or a Perl string.

C<locale> chooses the language for translated fields. If you omit it, the
module checks C<LC_ALL>, C<LC_MESSAGES>, then C<LANG>. Without a language
setting, it uses the base text. A missing translation also falls back to
less specific language forms, then the base text.

If the file cannot be read, C<new> throws an error. If the contents are
broken, it returns an entry whose C<valid> method is false.

=head2 valid, errors, diagnostics

    unless ($entry->valid) {
        warn join("\n", $entry->errors);
    }

C<errors> returns a list of problems with the main entry. C<diagnostics>
also includes problems with extra actions, such as "New Window." A broken
action is skipped. It does not hide an otherwise valid main entry.

=head1 READ APP DETAILS

=head2 name, generic_name, comment, icon, type

These methods return one string, or C<undef> if the field is missing.
C<name> is the app name. C<generic_name> is its general name, such as
"Web Browser." C<comment> is a short description.

C<icon> returns an icon name or path. It does not find or load the image.
C<type> is usually C<Application>, C<Link>, or C<Directory>.
Names, comments, and icons use the chosen language when a translation exists.

=head2 hidden, no_display, terminal, dbus_activatable

These methods return true or false. Missing fields are false.

C<hidden> means the entry is treated as removed. C<no_display> means it
should stay out of app menus. C<terminal> means it needs a terminal window.
C<dbus_activatable> means the app supports D-Bus launch requests.

=head2 categories, keywords

    my @categories = $entry->categories;
    my @keywords = $entry->keywords;

Return lists of strings. Keywords use the chosen language. The module reads
categories but does not decide where they belong in a menu.

=head2 file, id

C<file> returns the full source path, or C<undef> for text input.
C<id> is set only when L<PXDE::DesktopEntry::Catalog> finds the entry.
For example, C<vendor/app.desktop> has the ID C<vendor-app.desktop>.

=head2 get

    my $name = $entry->get('Name', locale => 'fr');
    my $items = $entry->get('Categories');
    my $name = $entry->get('Name', group => 'Desktop Action New');

Read a field by its key. The default group is C<Desktop Entry>.
The C<locale> option overrides the entry's language for this call.

Known fields are decoded. A list field returns a copied array reference.
Unknown fields return their raw text. A missing field returns C<undef>.

=head2 list

    my @items = $entry->list('Categories');

Return a field's values as a Perl list. This takes the same options as
C<get>. Missing fields and fields that are not lists return an empty list.

=head2 raw, groups, keys

    my $raw = $entry->raw('X-Example-Setting');
    my @groups = $entry->groups;
    my @keys = $entry->keys('Desktop Entry');

C<raw($key, $group)> reads a value without decoding its escapes. The default
group is C<Desktop Entry>. Spaces next to C<=> have already been removed.
A missing value returns C<undef>.

C<groups> and C<keys($group)> return sorted names. C<keys> also defaults to
C<Desktop Entry>. Unknown fields and groups are kept. There is no write API.

=head1 BUILD COMMAND ARGUMENTS

=head2 argv

    my @argv = $entry->argv;
    my @argv = $entry->argv(files => ['/tmp/one.txt', '/tmp/two.txt']);
    my @argv = $entry->argv(urls => ['https://example.org/']);
    my @argv = $entry->argv(action => 'New');

Return an argument list without running the command. It is not a shell
command string. Use C<files> or C<urls>, not both. Both take array references.
C<action> selects a valid action from C<actions>.

The desktop file's C<Exec> field controls the inputs:

=over 4

=item C<%f> and C<%F>

One local file or a list of local files. Supply C<files>. Remote files must
be downloaded or converted by the caller first.

=item C<%u> and C<%U>

One URL or a list of URLs. Supply C<urls>, or C<files> for local paths.

=item C<%c>, C<%i>, C<%k>, and C<%%>

C<%c> adds the app name. C<%i> adds C<--icon> and the app's icon value, or
nothing if no icon is set. C<%k> adds the source desktop-file path, or an
empty string when no path is known. C<%%> adds one percent sign.

=back

C<%f> and C<%u> reject more than one input. Call once per item if needed.
With no input, file and URL codes are removed. Later arguments stay in place.
Codes are expanded only once. Spaces in names stay within one argument.

Bad commands, invalid entries, and unknown actions throw errors. Field codes
inside quotes are rejected because the standard does not define their result.
Literal percent signs can still be quoted with C<%%>.

Supplied values are not read as shell code. A desktop file can still name
a shell as the program it wants to run. C<argv> returns Perl strings. If you
use your own process API, you must handle text encoding.

=head1 START AN APP

=head2 launch

    use Linux::Event::Loop;
    my $loop = Linux::Event::Loop->new;
    my $process = $entry->launch(
        loop => $loop,
        on_exit => sub ($process) {
            say $process->exit_code // 'Stopped by a signal';
            $loop->stop;
        },
    );
    $loop->run;

Returns a L<Linux::Event::Kernel::Process>. Linux::Event 0.120 or newer is
required. C<loop> is required. The entry's C<Path> sets the new process's
working folder. The parent's folder does not change. Setup errors throw.

Keep the loop running until the child exits. Linux::Event collects its exit
status; do not call C<waitpid> for the same child. C<on_exit> is optional.
Dropping the process variable does not stop cleanup. Destroying the loop
does not kill the child.

The method accepts these options:

=over 4

=item C<files>, C<urls>, C<action>

The same inputs as C<argv>.

=item C<terminal>

An array reference with the terminal program and its flags. For example:

    terminal => ['xfce4-terminal', '--disable-server', '--execute']

This is required when the entry has C<Terminal=true>. Choose flags that fit
your terminal. The app command is added after this list. The process object
tracks the terminal, which may exit at a different time from the app.

=item C<encoding>

The encoding for character arguments, such as C<UTF-8>. The default comes
from the process's current locale. Values already stored as bytes stay
bytes. An encoding error stops the launch before a child starts.

=item C<exec_fallback>

D-Bus launching is not supported. A C<DBusActivatable> entry throws an error
unless you set this to C<1>. That asks the library to use C<Exec> instead.
It still needs a valid C<Exec> field. Hidden entries cannot be launched.

=item C<on_exit>, C<on_error>

Callbacks passed to Linux::Event. C<on_exit> receives the process object.
C<on_error> receives the process object and its error.

=item C<stdin>, C<stdout>, C<stderr>

Passed to Linux::Event. By default, the child uses the parent's streams.
For example, C<stdout =E<gt> 'pipe'> lets C<on_stdout> receive output bytes.

=item C<on_stdout>, C<on_stderr>, C<on_stdout_eof>, C<on_stderr_eof>

Output callbacks passed to Linux::Event. See L<Linux::Event::Kernel::Process>
for their arguments and stream options.

=item C<env>

A hash reference that replaces the child's whole environment. Omit it to
keep the current environment. Program lookup uses the parent's C<PATH>,
even if the child gets a different value. Use a full program path if needed.

=back

=head1 LIMITS

This version does not edit files, find icon-theme images, or arrange menus.
It does not send D-Bus requests, startup notices, or activation tokens.
It does not choose a GPU or download remote files.

=head1 SEE ALSO

L<PXDE::DesktopEntry::Catalog>, L<Linux::Event::Kernel::Process>.
The source package also includes README.md, examples, and a release guide.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
