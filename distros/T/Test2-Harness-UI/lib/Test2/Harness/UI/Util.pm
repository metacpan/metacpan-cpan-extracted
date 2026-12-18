package Test2::Harness::UI::Util;
use strict;
use warnings;

our $VERSION = '0.001001';

use Carp qw/croak/;

use DateTime;
use File::Basename qw/dirname/;
use File::ShareDir();
use File::Spec;

use Test2::Harness::Util qw/mod2file/;
use Test2::Util::UUID qw/gen_uuid/;

use Importer Importer => 'import';

our @EXPORT = qw/share_dir share_file qdb_driver dbd_driver config_from_settings format_duration parse_duration is_invalid_subtest_name shown_error is_tz_offset day_start/;

my %SCHEMA_TO_QDB_DRIVER = (
    mariadb    => 'MariaDB',
    mysql      => 'MySQL',
    postgresql => 'PostgreSQL',
    sqlite     => 'SQLite',
);

my %SCHEMA_TO_DBD_DRIVER = (
    mariadb => 'DBD::MariaDB',
    mysql   => 'DBD::MariaDB',
);

my %BAD_ST_NAME = (
    '__ANON__'            => 1,
    'unnamed'             => 1,
    'unnamed subtest'     => 1,
    'unnamed summary'     => 1,
    '<UNNAMED ASSERTION>' => 1,
);

sub is_invalid_subtest_name {
    my ($name) = @_;
    return $BAD_ST_NAME{$name} // 0;
}

sub shown_error {
    my ($config, $err, %params) = @_;

    my $id = substr(lc(gen_uuid()), -12);
    warn "[error $id] $err" . ($err =~ m/\n\z/ ? '' : "\n");

    return "$err" if $config->single_user || ($ENV{T2_HARNESS_UI_ENV} // '') eq 'dev';
    return "Internal error (see server log, id $id)" unless $params{keep_message};

    my ($message) = split /\n/, "$err";
    # Strip the last " at FILE line N." that perl adds, and the ", <FH> line N" it adds after a read. FILE may contain spaces.
    $message =~ s/^(.*) at .+ line \d+(?:, <[^>]+> (?:line|chunk) \d+)?\.?$/$1/;
    return "$message (see server log, id $id)";
}

sub base_name {
    my ($in) = @_;

    my $out = lc($in);
    $out =~ s/\.sql$//;
    $out =~ s/\d+$//g;

    return $out;
}

sub qdb_driver {
    my $base = base_name(@_);
    return $SCHEMA_TO_QDB_DRIVER{$base};
}

sub dbd_driver {
    my $base = base_name(@_);
    return $SCHEMA_TO_DBD_DRIVER{$base};
}

# A checkout's share directory beside the lib this module was loaded from, so a checkout run on a perl with an older
# release installed serves its own templates. Only a UI checkout has share/templates/view.tx.
my $CHECKOUT_SHARE = do {
    my $root = dirname(dirname(dirname(dirname(dirname(File::Spec->rel2abs(__FILE__))))));
    -f "$root/share/templates/view.tx" ? "$root/share" : undef;
};

sub share_file {
    my ($file) = @_;

    my $dev = 'dev' eq ($ENV{T2_HARNESS_UI_ENV} || '');
    return File::ShareDir::dist_file('Test2-Harness-UI' => $file) unless $dev || $CHECKOUT_SHARE;

    my $path = ($dev ? 'share' : $CHECKOUT_SHARE) . "/$file";
    croak "Could not find '$file'" unless -e $path;

    return $path;
}

sub share_dir {
    my ($dir) = @_;

    my $root = 'dev' eq ($ENV{T2_HARNESS_UI_ENV} || '') ? 'share' : $CHECKOUT_SHARE // File::ShareDir::dist_dir('Test2-Harness-UI');
    my $path = "$root/$dir";

    croak "Could not find '$dir'" unless -d $path;

    return $path;
}

sub config_from_settings {
    my ($settings) = @_;

    my $db = $settings->prefix('yathui-db') or die "No DB settings";

    if (my $cmod = $db->config) {
        my $file = mod2file($cmod);
        require $file;

        return $cmod->yath_ui_config(%$$db);
    }

    my $dsn = $db->dsn;

    # Without a DSN or a driver the DSN stays empty, and callers that can use HTTP use it instead.
    my $driver = $db->driver;
    if (!$dsn && $driver) {
        my $name = $db->name;

        my @parts;
        push @parts => "dbname=$name" if $name;

        # A SQLite database is a file, named by dbname alone.
        if (lc($driver) ne 'sqlite') {
            if (my $socket = $db->socket) {
                my $ld = lc($driver);
                push @parts => $ld eq 'pg' ? "host=$socket" : "${ld}_socket=$socket";
            }
            else {
                my $host = $db->host;
                my $port = $db->port;

                push @parts => "host=$host" if $host;
                push @parts => "port=$port" if $port;
            }
        }

        $dsn = "dbi:$driver:" . join(';' => @parts);
    }

    require Test2::Harness::UI::Config;
    return Test2::Harness::UI::Config->new(
        dbi_dsn  => $dsn      // '',
        dbi_user => $db->user // '',
        dbi_pass => $db->pass // '',

        defined($db->legacy_uuid_lookup) ? (legacy_uuid_lookup => $db->legacy_uuid_lookup) : (),
        defined($db->multi_statements)   ? (multi_statements   => $db->multi_statements)   : (),
    );
}

sub format_duration {
    my $seconds = shift;

    my $minutes = int($seconds / 60);
    my $hours   = int($minutes / 60);
    my $days    = int($hours / 24);

    $minutes %= 60;
    $hours   %= 24;

    $seconds -= $minutes * 60;
    $seconds -= $hours * 60 * 60;
    $seconds -= $days * 60 * 60 * 24;

    my @dur;
    push @dur => sprintf("%02dd",   $days)    if $days;
    push @dur => sprintf("%02dh",   $hours)   if @dur || $hours;
    push @dur => sprintf("%02dm",   $minutes) if @dur || $minutes;
    push @dur => sprintf("%07.4fs", $seconds);

    return join ':' => @dur;
}

sub parse_duration {
    my $duration = shift;

    return 0 unless $duration;

    return $duration unless $duration =~ m/:?.*[dhms]$/i;

    my $out = 0;

    my (@parts) = split ':' => $duration;
    for my $part (@parts) {
        my ($num, $type) = ($part =~ m/^([0-9\.]+)([dhms])$/);

        unless ($num && $type) {
            warn "invalid duration section '$part'";
            next;
        }

        if ($type eq 'd') {
            $out += ($num * 60 * 60 * 24);
        }
        elsif ($type eq 'h') {
            $out += ($num * 60 * 60);
        }
        elsif ($type eq 'm') {
            $out += ($num * 60);
        }
        else {
            $out += $num;
        }
    }

    return $out;
}

sub is_tz_offset {
    my ($val) = @_;
    return 0 unless defined($val) && !ref($val) && $val =~ m/\A-?\d{1,4}\z/;
    return abs($val) <= 1440 ? 1 : 0;
}

sub day_start {
    my ($year, $month, $day, $offset) = @_;
    return DateTime->new(year => $year, month => $month, day => $day, time_zone => 'UTC')->add(minutes => $offset // 0);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Util - Helper functions for the UI and its yath commands.

=head1 DESCRIPTION

Functions for finding share files, picking database drivers, building a
config from yath settings, formatting durations, and finding the start of a
day in the viewer's zone. Every function is exported by default.

=head1 SYNOPSIS

    use Test2::Harness::UI::Util qw/share_dir config_from_settings format_duration/;

    my $templates = share_dir('templates');
    my $config    = config_from_settings($settings);

    print format_duration(3725.5), "\n";    # 01h:02m:05.5000s

=head1 EXPORTS

=over 4

=item $path = share_dir($dir)

Returns the path of a directory in the distribution's share directory. Croaks
if there is no such directory.

=item $path = share_file($file)

Returns the path of a file in the share directory. Croaks if there is no such
file.

=item $name = qdb_driver($schema)

Returns the L<DBIx::QuickDB> driver for a schema name: C<postgresql>,
C<mysql>, C<mariadb>, or C<sqlite>. Returns undef for any other name. A
trailing version number or C<.sql> is ignored, so C<postgresql.sql> works.

=item $class = dbd_driver($schema)

Returns C<DBD::MariaDB> for C<mysql> and C<mariadb>, and undef for the other
schemas, which use their usual DBD driver.

=item $config = config_from_settings($settings)

Returns a L<Test2::Harness::UI::Config> built from the C<yathui-db> options
of yath settings (L<App::Yath::Plugin::YathUIDB>). It uses
C<--yathui-db-dsn>, or builds a DSN from the driver, name, host, port, and
socket options.

    yath test --yathui-db-driver Pg --yathui-db-name yathui --yathui-db-host db.example.com

B<NOTES:>

=over 4

=item 1.

If C<--yathui-db-config> names a module, the module is loaded and this
returns C<< MODULE->yath_ui_config(%options) >> instead.

=item 2.

With neither a DSN nor a driver the config gets an empty DSN. Commands that
can reach the UI over HTTP, such as C<yath recent>, then do that instead.

=item 3.

Dies if the settings have no C<yathui-db> options.

=back

=item $string = format_duration($seconds)

Formats seconds as days, hours, minutes, and seconds, such as
C<01h:02m:05.5000s>. Leading units that are zero are left out.

=item $seconds = parse_duration($string)

Turns a string from C<format_duration()> back into seconds. Returns a plain
number unchanged, and 0 for an empty value. Warns about a part it cannot
parse and skips it.

=item $bool = is_invalid_subtest_name($name)

Returns true for the placeholder names unnamed subtests get, such as
C<__ANON__> and C<unnamed subtest>.

=item $text = shown_error($config, $error)

=item $text = shown_error($config, $error, keep_message => 1)

Returns the text to show a browser for an error, and warns with the full
error under a short id.

    my $text = shown_error($config, "Invalid Username (bob) at lib/Foo.pm line 12.\n");
    # Internal error (see server log, id 3f9a1c0e7b2d)

    $text = shown_error($config, "Invalid Username (bob) at lib/Foo.pm line 12.\n", keep_message => 1);
    # Invalid Username (bob) (see server log, id 3f9a1c0e7b2d)

The full error is returned instead in single-user mode, or when
C<T2_HARNESS_UI_ENV> is C<dev>.

B<Arguments:>

=over 4

=item * keep_message => $bool - Optional: Keep the first line of the error, without its C<at FILE line N>, in place of C<Internal error>.

=back

=item $bool = is_tz_offset($minutes)

Returns true if C<$minutes> is a time zone offset the UI accepts from a
browser: whole minutes from -1440 to 1440.

=item $dt = day_start($year, $month, $day, $offset)

Returns a UTC L<DateTime> for midnight of that day in the viewer's zone.
C<$offset> is in minutes behind UTC, as the browser's
C<Date.getTimezoneOffset()> returns it. Without it the day is a UTC day.

    my $start = day_start(2026, 12, 4, 480);    # 2026-12-04T08:00:00 UTC, midnight in PST

Dies if the date does not exist.

=back

=head1 NOTES

=over 4

=item 1.

C<share_dir()> and C<share_file()> look in the F<share/> directory beside the
F<lib/> this module was loaded from, if that directory holds the UI's
templates, as in a checkout. Otherwise they use the installed share directory.

=item 2.

When C<T2_HARNESS_UI_ENV> is C<dev>, C<share_dir()> and C<share_file()> look
in F<share/> under the current directory instead.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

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
