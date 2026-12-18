# Test origin: AI
use Test2::V0;

use Test2::Harness::Settings;
use Test2::Harness::UI::Util qw/config_from_settings/;

# config_from_settings() turns the --yathui-db-* options into a Config. No
# database is opened, so this runs without any database server.

my @FIELDS = qw/config driver name user pass dsn host port socket legacy_uuid_lookup multi_statements/;

sub config_for {
    my %set      = @_;
    my $settings = Test2::Harness::Settings->new('yathui-db' => {(map { $_ => undef } @FIELDS), %set});
    return config_from_settings($settings);
}

subtest dsn => sub {
    is(config_for(driver => 'SQLite', name => '/tmp/ui.sqlite', host => 'ignored', socket => '/ignored')->dbi_dsn, 'dbi:SQLite:dbname=/tmp/ui.sqlite',                  "SQLite is named by its file alone");
    is(config_for(driver => 'Pg', name => 'ui', socket => '/run/pg')->dbi_dsn,                                     'dbi:Pg:dbname=ui;host=/run/pg',                     "A PostgreSQL socket is its host");
    is(config_for(driver => 'MariaDB', name => 'ui', socket => '/run/my.sock')->dbi_dsn,                           'dbi:MariaDB:dbname=ui;mariadb_socket=/run/my.sock', "A MariaDB socket gets the driver's prefix");
    is(config_for(driver => 'MariaDB', name => 'ui', host => 'db', port => 3306)->dbi_dsn,                         'dbi:MariaDB:dbname=ui;host=db;port=3306',           "Host and port");
    is(config_for(driver => 'Pg', name => 'ui', dsn => 'dbi:Pg:dbname=other')->dbi_dsn,                            'dbi:Pg:dbname=other',                               "dsn is used in place of the parts");
    is(config_for()->dbi_dsn,                                                                                      '',                                                  "With no DSN and no driver the DSN is empty, so callers can use HTTP");
};

subtest credentials => sub {
    my $config = config_for(driver => 'Pg', name => 'ui', user => 'yath', pass => 'secret');
    is($config->dbi_user, 'yath',   "User");
    is($config->dbi_pass, 'secret', "Password");

    $config = config_for(driver => 'Pg', name => 'ui');
    is($config->dbi_user, '', "No user is an empty string");
    is($config->dbi_pass, '', "No password is an empty string");
};

subtest legacy_uuid_lookup => sub {
    is(config_for(driver => 'MariaDB', name => 'ui')->legacy_uuid_lookup,                          1, "On by default for MariaDB");
    is(config_for(driver => 'Pg', name => 'ui')->legacy_uuid_lookup,                               0, "Off by default for PostgreSQL");
    is(config_for(driver => 'MariaDB', name => 'ui', legacy_uuid_lookup => 0)->legacy_uuid_lookup, 0, "Turned off");
    is(config_for(driver => 'Pg', name => 'ui', legacy_uuid_lookup => 1)->legacy_uuid_lookup,      1, "Turned on");
};

subtest multi_statements => sub {
    is(config_for(driver => 'MariaDB', name => 'ui')->multi_statements, undef, "Unset by default, so batching stays off");
    is(config_for(driver => 'MariaDB', name => 'ui', multi_statements => 0)->multi_statements, 0, "Turned off");
    is(config_for(driver => 'MariaDB', name => 'ui', multi_statements => 1)->multi_statements, 1, "Turned on");
};

my %got;
{

    package My::UIConfig;
    sub yath_ui_config { my $class = shift; %got = @_; return 'built' }
}

subtest config_module => sub {
    local $INC{'My/UIConfig.pm'} = __FILE__;

    is(config_for(config => 'My::UIConfig', name => 'ui', user => 'yath'), 'built', "The config module builds the config");
    is($got{name},                                                         'ui',    "It gets the options");
    is($got{user},                                                         'yath',  "All of them");
};

like(dies { config_for(dsn => 'dbi:mysql:dbname=ui') }, qr/DBD::MariaDB only/, "A dbi:mysql: DSN is refused");

done_testing;
