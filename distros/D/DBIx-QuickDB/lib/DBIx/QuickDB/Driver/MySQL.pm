package DBIx::QuickDB::Driver::MySQL;
use strict;
use warnings;

our $VERSION = '0.000067';

use Capture::Tiny qw/capture/;
use Carp qw/confess croak/;
use DBIx::QuickDB::Util qw/strip_hash_defaults find_bin/;
use Scalar::Util qw/reftype blessed/;

use parent 'DBIx::QuickDB::Driver';
use DBIx::QuickDB::Util::HashBase qw{
    <data_dir <temp_dir <socket <pid_file <cfg_file

    +dbd_driver
    <mysqld_provider
    <use_bootstrap
    <use_installdb

    <character_set_server

    <config
};

sub provider        { croak "'$_[0]' does not implement provider" }
sub verify_provider { croak "'$_[0]' does not implement verify_provider" }

# True when we are running as root (EUID 0) on a platform where that matters.
# mysqld/mariadbd refuse to start as root without an explicit user=root. Factored
# out as a method so tests can simulate root without actually being it. $> is not
# meaningful on Windows, so it never reports root there.
sub _run_as_root { $^O ne 'MSWin32' && $> == 0 }

sub dbd_driver_order { shift; grep { $_ } @_, 'DBD::MariaDB', 'DBD::mysql' }

my %DSN_DRIVER = ('DBD::MariaDB' => 'MariaDB', 'DBD::mysql' => 'mysql');

sub server_bin_list  { qw/mysqld/ }
sub client_bin_list  { qw/mysql/ }
sub install_bin_list { qw/mysql_install_db/ }
sub server_bin       { $_[0]->provider_info->{server_bin}  }
sub client_bin       { $_[0]->provider_info->{client_bin}  }
sub install_bin      { $_[0]->provider_info->{install_bin} }
sub error_log        { "$_[0]->{+DIR}/error.log" }

my %PROVIDER_CACHE;
sub provider_info {
    my $this = shift;

    my $class = blessed($this) || $this;
    return $PROVIDER_CACHE{$class} if $PROVIDER_CACHE{$class};

    my %found;

    my $viable = 0;
    for my $bin ($this->server_bin_list) {
        if (my $mysqld = find_bin($bin)) {
            $found{server_bin} = $mysqld if $this->verify_provider($mysqld);
            last if $found{server_bin};
        }
    }

    return $PROVIDER_CACHE{$class} = {} unless $found{server_bin};

    for my $bin ($this->client_bin_list) {
        if (my $mysql = find_bin($bin)) {
            $found{client_bin} = $mysql;
            last;
        }
    }

    return $PROVIDER_CACHE{$class} = {} unless $found{client_bin};

    for my $bin ($this->install_bin_list) {
        if (my $install = find_bin($bin)) {
            my ($stdout, $stderr) = capture { system($install, '--help') };
            my $output = $stdout . "\n" .  $stderr;
            unless ($output =~ m/is deprecated/) {
                $found{install_bin} = $install;
            }
            last if $found{install_bin};
        }
    }

    return $PROVIDER_CACHE{$class} = \%found;
}

sub choose {
    my $this = shift;
    my ($params) = @_;

    my $spec = {bootstrap => 1, load_sql => 1, dbd_driver => $params ? $params->{dbd_driver} : undef};

    require DBIx::QuickDB::Driver::MariaDB;
    my ($ok, $why) = DBIx::QuickDB::Driver::MariaDB->viable($spec);
    return 'DBIx::QuickDB::Driver::MariaDB' if $ok;

    require DBIx::QuickDB::Driver::MySQLCom;
    ($ok, $why) = DBIx::QuickDB::Driver::MySQLCom->viable($spec);
    return 'DBIx::QuickDB::Driver::MySQLCom' if $ok;

    require DBIx::QuickDB::Driver::Percona;
    ($ok, $why) = DBIx::QuickDB::Driver::Percona->viable($spec);
    return 'DBIx::QuickDB::Driver::Percona' if $ok;

    return undef;
}

sub viable {
    my $this = shift;
    my ($spec) = @_;

    require DBIx::QuickDB::Driver::MariaDB;
    require DBIx::QuickDB::Driver::MySQLCom;
    require DBIx::QuickDB::Driver::Percona;

    my ($ok1, $why1) = DBIx::QuickDB::Driver::MariaDB->viable($spec);
    my ($ok2, $why2) = DBIx::QuickDB::Driver::MySQLCom->viable($spec);
    my ($ok3, $why3) = DBIx::QuickDB::Driver::Percona->viable($spec);

    return (1, undef) if $ok1 || $ok2 || $ok3;

    return (0, join("\n" => $why1, $why2, $why3));
}

sub new {
    my $class = shift;

    if ($class eq __PACKAGE__) {
        my $params     = @_ == 1 ? $_[0] : {@_};
        my $real_class = $class->choose($params) or croak($class->_dbd_driver_error($params) // "Neither MariaDB, MySQL (Oracle/Community), or Percona are viable");
        return $real_class->new(@_);
    }

    my $self = @_ == 1 ? $_[0] : {@_};
    bless($self, $class);
    $self->init();

    return $self;
}

sub version_string {
    my ($class_or_self, @other) = @_;

    my $binary;

    # Go in reverse order assuming the last param hash provided is most important
    for my $arg (reverse @_) {
        my $type = reftype($arg) or next;    # skip if not a ref
        next unless $type eq 'HASH';         # We have a hashref, possibly blessed

        # If we find a launcher we are done looping, we want to use this binary.
        if (blessed($arg) && $arg->can('server_bin')) {
            $binary = $arg->server_bin and last;
        }

        for my $l (qw/server_bin mysqld mariadbd/) {
            $binary = $arg->{$l} and last;
        }

        last if $binary;
    }

    unless ($binary) {
        if ($class_or_self eq __PACKAGE__) {
            my ($params) = grep { reftype($_) && reftype($_) eq 'HASH' && !blessed($_) } reverse @other;
            my $sel = $class_or_self->choose($params) or croak($class_or_self->_dbd_driver_error($params // {}) // "Could not find a viable server binary");
            $binary = $sel->server_bin;
        }
        else {
            $binary = $class_or_self->server_bin;
        }
    }

    croak "Could not find a viable server binary" unless $binary;

    # Call the binary with '-V', capturing and returning the output using backticks.
    my ($v, $stderr) = capture { system($binary, '-V') };

    return $v;
}

sub dbd_driver {
    my $in = shift;
    my ($want) = @_;

    $want //= $in->{+DBD_DRIVER} if blessed($in);

    for my $driver ($want ? ($want) : $in->dbd_driver_order) {
        next unless $DSN_DRIVER{$driver};
        my $file = $driver;
        $file =~ s{::}{/}g;
        $file .= ".pm";
        eval { require($file); 1 } or next;

        return $in->{+DBD_DRIVER} = $driver if blessed($in);
        return $driver;
    }

    return undef;
}

sub _dbd_driver_error {
    my $this = shift;
    my ($spec) = @_;

    my $want = $spec->{dbd_driver} // (blessed($this) ? $this->{+DBD_DRIVER} : undef);
    return undef if $this->dbd_driver($want);

    return "Could not load either 'DBD::MariaDB' or 'DBD::mysql', needed for everything" unless $want;
    return "dbd_driver '$want' is not supported, use 'DBD::MariaDB' or 'DBD::mysql'"     unless $DSN_DRIVER{$want};
    return "Could not load '$want', the requested dbd_driver";
}

sub list_env_vars {
    my $self = shift;
    return (
        $self->SUPER::list_env_vars(),
        qw{
            LIBMYSQL_ENABLE_CLEARTEXT_PLUGIN LIBMYSQL_PLUGINS
            LIBMYSQL_PLUGIN_DIR MYSQLX_TCP_PORT MYSQLX_UNIX_PORT MYSQL_DEBUG
            MYSQL_GROUP_SUFFIX MYSQL_HISTFILE MYSQL_HISTIGNORE MYSQL_HOME
            MYSQL_HOST MYSQL_OPENSSL_UDF_DH_BITS_THRESHOLD
            MYSQL_OPENSSL_UDF_DSA_BITS_THRESHOLD
            MYSQL_OPENSSL_UDF_RSA_BITS_THRESHOLD MYSQL_PS1 MYSQL_PWD
            MYSQL_SERVER_PREPARE MYSQL_TCP_PORT MYSQL_TEST_LOGIN_FILE
            MYSQL_TEST_TRACE_CRASH MYSQL_TEST_TRACE_DEBUG MYSQL_UNIX_PORT
        }
    );
}

sub _default_paths {
    my $class = shift;

    return (
        server => $class->server_bin,
        client => $class->client_bin,
    );
}

sub _default_config {
    my $self = shift;

    my $dir = $self->dir;
    my $data_dir = $self->data_dir;
    my $temp_dir = $self->temp_dir;
    my $pid_file = $self->pid_file;
    my $socket   = $self->socket;

    return (
        client => {
            'socket' => $socket,
        },

        mysql_safe => {
            'socket' => $socket,
        },

        mysql => {
            'socket'         => $socket,
        },

        mysqld => {
            'datadir'  => $data_dir,
            'pid-file' => $pid_file,
            'socket'   => $socket,
            'tmpdir'   => $temp_dir,

            'log_error'                      => "$dir/error.log",
            'secure_file_priv'               => $dir,
            'default_storage_engine'         => 'InnoDB',
            'innodb_buffer_pool_size'        => '20M',

            # MariaDB 10.11+ reserves address space for the maximum, default
            # 8T, which Cygwin cannot map. The server raises the max to match
            # a larger configured size on its own.
            'loose-innodb_buffer_pool_size_max' => '20M',

            'key_buffer_size'                => '20M',
            'max_connections'                => '100',
            'server-id'                      => '1',
            'skip_grant_tables'              => '1',
            'skip_external_locking'          => '',
            'skip_networking'                => '1',
            'skip_name_resolve'              => '1',

            # The X Plugin (MySQL/Percona 5.7.12+) defaults ON with a GLOBAL
            # default socket (/tmp/mysqlx.sock) and TCP port (33060), so
            # concurrent instances contend on shared resources even though
            # each has its own datadir/socket. The loose- prefix downgrades
            # the option to a warning on servers without the plugin (MariaDB,
            # old MySQL) instead of a fatal unknown-variable error.
            'loose-mysqlx'                   => 'OFF',
            'max_allowed_packet'             => '1M',
            'max_binlog_size'                => '20M',
            'myisam_sort_buffer_size'        => '8M',
            'net_buffer_length'              => '8K',
            'read_buffer_size'               => '256K',
            'read_rnd_buffer_size'           => '512K',
            'sort_buffer_size'               => '512K',
            'table_open_cache'               => '64',
            'thread_cache_size'              => '8',
            'thread_stack'                   => '192K',
            'innodb_io_capacity'             => '2000',
            'innodb_max_dirty_pages_pct'     => '0',
            'innodb_max_dirty_pages_pct_lwm' => '0',

            'character_set_server' => $self->{+CHARACTER_SET_SERVER},

            # Modern mysqld/mariadbd refuse to run as root (EUID 0) unless
            # explicitly told 'user=root'. QuickDB has no dedicated service
            # account to drop to, so when we ARE root we tell the server to stay
            # root -- this is exactly the documented override. Every server
            # invocation (bootstrap/--initialize/start) reads this defaults file,
            # so a single config entry covers them all. As a non-root user the
            # option would be ignored with a warning, so only add it as root.
            $self->_run_as_root ? ('user' => 'root') : (),

            defined($ENV{QDB_MYSQL_SSL_FIPS}) ? ('ssl_fips_mode' => "$ENV{QDB_MYSQL_SSL_FIPS}") : (),
        },
    );
}

sub init {
    my $self = shift;
    $self->SUPER::init();

    $self->dbd_driver; # Vivify this

    $self->{+CHARACTER_SET_SERVER} //= 'UTF8MB4';

    $self->{+DATA_DIR} = $self->{+DIR} . '/data';
    $self->{+TEMP_DIR} = $self->{+DIR} . '/temp';
    $self->{+CFG_FILE} = $self->{+DIR} . '/my.cfg';
    $self->{+PID_FILE} = $self->{+DIR} . '/mysql.pid';
    $self->{+SOCKET} ||= $self->{+DIR} . '/mysql.sock';

    $self->{+USERNAME} ||= 'root';

    my %defaults = $self->_default_paths;
    $self->{$_} ||= $defaults{$_} for keys %defaults;

    my %cfg_defs = $self->_default_config;
    my $cfg = { %{$self->{+CONFIG} || {}} };
    $self->{+CONFIG} = $cfg;

    for my $key (keys %cfg_defs) {
        if (defined $cfg->{$key}) {
            my $subdft = $cfg_defs{$key};
            my $subcfg = { %{$cfg->{$key}} };
            $cfg->{$key} = $subcfg;

            for my $skey (keys %$subdft) {
                next if defined $subcfg->{$skey};
                $subcfg->{$skey} = $subdft->{$skey};
            }
        }
        else {
            $cfg->{$key} = $cfg_defs{$key};
        }
    }
}

sub clone_data {
    my $self = shift;

    my $config = strip_hash_defaults(
        $self->{+CONFIG},
        {$self->_default_config},
    );

    return (
        $self->SUPER::clone_data(),

        CONFIG()     => $config,
        DBD_DRIVER() => $self->{+DBD_DRIVER},
    );
}

sub write_config {
    my $self = shift;
    my (%params) = @_;

    my $cfg_file = $self->{+CFG_FILE};
    open(my $cfh, '>', $cfg_file) or die "Could not open config file: $!";
    my $conf = $self->{+CONFIG};
    for my $section (sort keys %$conf) {
        my $override = $params{$section} // {};

        my $sconf = $conf->{$section} or next;

        $sconf = { %$sconf, %{$override->{add}} } if $override->{add};

        print $cfh "[$section]\n";
        for my $key (sort keys %$sconf) {
            my $val = $sconf->{$key};
            next unless defined $val;

            next if $override->{skip} && ($key =~ $override->{skip} || $val =~ $override->{skip});

            if (length($val)) {
                print $cfh "$key = $val\n";
            }
            else {
                print $cfh "$key\n";
            }
        }

        print $cfh "\n";
    }
    close($cfh);

    return;
}

sub bootstrap {
    my $self = shift;

    my $data_dir = $self->{+DATA_DIR};
    my $temp_dir = $self->{+TEMP_DIR};

    mkdir($data_dir) or die "Could not create data dir: $!";
    mkdir($temp_dir) or die "Could not create temp dir: $!";

    my $init_file = "$self->{+DIR}/init.sql";
    open(my $init, '>', $init_file) or die "Could not open init file: $!";
    print $init "DROP DATABASE IF EXISTS test;\n";
    print $init "CREATE DATABASE quickdb;\n";
    close($init);

    return $init_file;
}

sub load_sql {
    my $self = shift;
    my ($db_name, $file) = @_;

    my $cfg_file = $self->{+CFG_FILE};

    $self->run_command(
        [
            $self->client_bin,
            "--defaults-file=$cfg_file",
            '-u' => 'root',
            $db_name,
        ],
        {stdin => $file},
    );
}

sub shell_command {
    my $self = shift;
    my ($db_name) = @_;

    my $cfg_file = $self->{+CFG_FILE};
    return ($self->client_bin, "--defaults-file=$cfg_file", $db_name);
}

sub start_command {
    my $self = shift;

    my $cfg_file = $self->{+CFG_FILE};
    return ($self->server_bin, "--defaults-file=$cfg_file", '--skip-grant-tables');
}

# The 'mysql' schema exists from install time; 'quickdb' may not yet (MySQL's
# --initialize bootstrap starts the server before loading the SQL creating it).
sub start {
    my $self = shift;
    return if $self->started;

    $self->SUPER::start(@_);
    $self->_wait_for_connect('mysql');

    return;
}

sub connect_string {
    my $self = shift;
    my ($db_name) = @_;
    $db_name = 'quickdb' unless defined $db_name;

    my $dbd = $self->dbd_driver or croak $self->_dbd_driver_error({});
    my $dsn = $DSN_DRIVER{$dbd};

    return "dbi:$dsn:dbname=$db_name;" . lc($dsn) . "_socket=$self->{+SOCKET}";
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickDB::Driver::MySQL - Get ANY MySQL driver for DBIx::QuickDB.

=head1 DESCRIPTION

ANY MySQL driver for L<DBIx::QuickDB>.

This will automatically pick L<DBIx::QuickDB::Driver::MariaDB>,
L<DBIx::QuickDB::Driver::MySQLCom>, or L<DBIx::QuickDB::Driver::Percona>
depending on which provider your MySQL was built by.

This also serves as the base class for all 3 of the above drivers.

=head1 SYNOPSIS

See L<DBIx::QuickDB>.

=head1 MYSQL SPECIFIC OPTIONS

=over 4

=item dbd_driver => $DRIVER

Either L<DBD::MariaDB> or L<DBD::mysql>, and any other name is refused. When
given, only that DBD is used, and
C<viable()> reports the driver not viable if it cannot be loaded. When not
given, DBD::MariaDB is used if installed, otherwise DBD::mysql.

Without C<dbd_driver>, an environment variable can name a DBD to try before
that default order:

    QDB_MYSQLD_DBD=DBD::mysql prove -l t/

=over 4

=item * MariaDB servers read C<QDB_MARIADB_DBD>, then C<QDB_MYSQLD_DBD>.

=item * MySQL Community servers read C<QDB_MYSQLD_DBD>.

=item * Percona servers read C<QDB_PERCONA_DBD>, then C<QDB_MYSQLD_DBD>.

=back

If the named DBD is not DBD::MariaDB or DBD::mysql, or cannot be loaded, it is
skipped.

=back

=head1 NOTES

=over 4

=item 1.

The generic C<MySQL> driver tries MariaDB, then MySQL Community, then Percona,
and takes the first whose server binary is anywhere on C<PATH>. A MariaDB later
in C<PATH> wins over a MySQL or Percona install that comes first. Name
C<MariaDB>, C<MySQLCom> or C<Percona> as the driver to pick one.

=back

=head1 RUNNING AS ROOT

Modern C<mysqld>/C<mariadbd> refuse to start as the C<root> user (EUID 0)
unless explicitly given C<--user=root>. When DBIx::QuickDB detects it is running
as root it adds C<user = root> to the generated defaults file automatically, so
bootstrap and server startup work without any extra configuration. As a
non-root user nothing is added. (This differs from the PostgreSQL driver, whose
C<initdb>/C<postgres> refuse to run as root with no override and so are simply
declared non-viable under EUID 0.)

=head1 ENVIRONMENT VARIABLES

=head2 QDB_MYSQL_SSL_FIPS

Set to 1 to enable, 0 to disable or enter any string accepted by the
C<ssl_fips_mode> mysqld config option. If this environment variable is not
defined then the C<ssl_fips_mode> option will not be included in the generated
config file at all by default.

This is mainly used to allow this dists test suite to pass on systems where
FIPS is required and enforced.

=head1 SOURCE

The source code repository for DBIx-QuickDB can be found at
F<https://github.com/exodist/DBIx-QuickDB/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 COPYRIGHT

Copyright 2020 Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See F<http://dev.perl.org/licenses/>

=cut
