use Test2::V0 -target => 'DBIx::QuickDB::Driver::DuckDB';

# The duckdb CLI writes the database file that DBD::DuckDB opens, so the driver
# is not viable when the CLI is a newer DuckDB than DBD::DuckDB's library.

my $newer = sub { $CLASS->_cli_is_newer(@_) };

ok($newer->('v2.0.1 (Cyanoptera) 8d78114e90', 'v1.5.3'), "A newer major version is newer");
ok($newer->('v1.6.0',                         'v1.5.3'), "A newer minor version is newer");
ok(!$newer->('v1.5.9',                        'v1.5.3'), "A newer patch version is not");
ok(!$newer->('v2.0.1',                        'v2.0.1'), "The same version is not");
ok(!$newer->('v1.5.3',                        'v2.0.1'), "An older CLI is not, since a newer library reads its files");
ok(!$newer->('unknown',                       'v2.0.1'), "A version that does not parse counts as matching");

SKIP: {
    skip "DBD::DuckDB is not installed", 3 unless eval { require DBD::DuckDB; 1 };

    # Any executable will do as the command, since its version comes from the mock.

    my $mock_lib = mock 'DBD::DuckDB::FFI' => (override => [duckdb_library_version => sub { 'v1.5.3' }]);
    my $mock_cli = mock $CLASS             => (override => [version_string         => sub { "v2.0.1 (Cyanoptera) 8d78114e90\n" }]);

    my ($ok, $why) = $CLASS->viable({duckdb => $^X});
    ok(!$ok, "Not viable when the CLI is newer than the library");
    like($why, qr/'duckdb' command \(v2\.0\.1 \(Cyanoptera\) 8d78114e90\) is newer than the DuckDB library DBD::DuckDB uses \(v1\.5\.3\)/, "and says which versions");

    $mock_lib->override(duckdb_library_version => sub { 'v2.0.1' });
    ($ok, $why) = $CLASS->viable({duckdb => $^X});
    ok($ok, "Viable when they match") or diag($why);
}

done_testing;
