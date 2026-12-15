#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use vars qw( $DEBUG );
    use Test::More;
    use Module::Generic::File qw( tempdir );
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
    $DEBUG ||= 4 if( exists( $ENV{AUTOMATED_TESTING} ) );
};

BEGIN
{
    plan skip_all => 'DBI and DBD::SQLite are required for database verification' unless( eval{ require DBI; require DBD::SQLite; 1 } );
    use_ok( 'Cookie::Jar' ) || BAIL_OUT( 'Unable to load Cookie::Jar' );
};

use strict;
use warnings;

my $dir = tempdir( mode => 0700, cleanup => 1 ) || BAIL_OUT( Module::Generic::File->error );
my $sqlite = eval{ require File::Which; File::Which::which( 'sqlite3' ) };
my $jar = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
BAIL_OUT( $jar->error ) unless( $jar->add( name => 'sid', value => 'original', domain => 'app.example.com', implicit => 1, path => '/', expires => '+1d' ) );

sub connect_db
{
    my $file = shift( @_ );
    return( DBI->connect( "dbi:SQLite:dbname=$file", '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1 } ) );
}

sub check_value
{
    my( $file, $expected, $label ) = @_;
    my $dbh = connect_db( $file );
    my( $value ) = $dbh->selectrow_array( q{SELECT value FROM moz_cookies WHERE name = 'sid'} );
    is( $value, $expected, $label );
    $dbh->disconnect;
}

# NOTE: DBI transaction and callback lifetime
subtest 'DBI transaction and callback lifetime' => sub
{
    my $file = "$dir/dbi.sqlite";
    ok( $jar->save_as_mozilla( $file, use_dbi => 1, rollback => 1 ), 'DBI commits successfully' ) || BAIL_OUT( $jar->error );
    check_value( $file, 'original', 'Cookie survives disconnect' );
    ok( !$jar->_error_callbacks( 'save_as_mozilla' ), 'Cleanup callback removed on success' );
    ok( !$jar->_error_callbacks( 'save_as_mozilla_rollback' ), 'No rollback callback remains' );
    {
        no warnings 'redefine';
        # Fail after the existing table has been dropped and recreated.
        local *Cookie::Jar::scan = sub{ return( shift->error( 'Injected scan failure' ) ); };
        ok( !defined( $jar->save_as_mozilla( $file, use_dbi => 1, overwrite => 1, rollback => 1 ) ), 'Overwrite reports failure' );
        like( $jar->error->message, qr/Injected scan failure/, 'Original diagnostic preserved' );
    }
    check_value( $file, 'original', 'Rollback restores original table and cookie' );
    ok( !$jar->_error_callbacks( 'save_as_mozilla' ), 'Cleanup callback removed on failure' );
};

# NOTE: Automatic fallback and explicit backend selection
subtest 'Automatic fallback and explicit backend selection' => sub
{
    SKIP:
    {
        unless( $sqlite )
        {
            skip( 'sqlite3 executable is not installed', 14 );
        }
        my $automatic = "$dir/automatic.sqlite";
        my $required = "$dir/required.sqlite";
        my $explicit = "$dir/explicit.sqlite";
        my $conflict = "$dir/conflict.sqlite";
        my $calls = 0;
        {
            no warnings 'redefine';
            local *DBI::connect = sub{ $calls++; die( 'Injected DBI connection failure' ); };
            ok( $jar->save_as_mozilla( $automatic ), 'Automatic selection falls back to sqlite3' ) || diag( $jar->error );
            is( $calls, 1, 'DBI attempted once' );
            ok( !defined( $jar->save_as_mozilla( $required, use_dbi => 1 ) ), 'Mandatory DBI does not fall back' );
            like( $jar->error->message, qr/Injected DBI connection failure/, 'Connection diagnostic preserved' );
            ok( !-e( $required ), 'No CLI database created for mandatory DBI' );
            is( $calls, 2, 'Mandatory DBI attempted once' );
            ok( $jar->save_as_mozilla( $explicit, sqlite => $sqlite, rollback => 1 ), 'Explicit CLI commits successfully' ) || diag( $jar->error );
            is( $calls, 2, 'Explicit CLI bypasses DBI' );
            ok( !defined( $jar->save_as_mozilla( $conflict, use_dbi => 1, sqlite => $sqlite ) ), 'Conflicting backend options rejected' );
            ok( !-e( $conflict ), 'Conflicting options create no database' );
            is( $calls, 2, 'Conflicting options do not invoke DBI' );
        }
        if( -s( $automatic ) ) { check_value( $automatic, 'original', 'Fallback persists the cookie' ); }
        else { fail( 'Fallback persists the cookie' ); }
        if( -s( $explicit ) ) { check_value( $explicit, 'original', 'CLI commit persists the cookie' ); }
        else { fail( 'CLI commit persists the cookie' ); }
        ok( !$jar->_error_callbacks( 'save_as_mozilla' ), 'No cleanup callback remains' );
    };
};

# Exercise the version-dependent update of an existing SQLite database.
# NOTE: CLI updates an existing Mozilla database
subtest 'CLI updates an existing Mozilla database' => sub
{
    SKIP:
    {
        skip( 'sqlite3 executable is not installed' ) if( !$sqlite );
        my $file = "$dir/cli-update.sqlite";
        ok( $jar->save_as_mozilla( $file, sqlite => $sqlite, rollback => 1 ), 'CLI creates the database' ) || do{ diag( $jar->error ); return; };
        my $updated = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        ok( $updated->add( name => 'sid', value => 'updated', domain => 'app.example.com', implicit => 1, path => '/', expires => '+1d' ), 'Updated cookie created' ) || do{ diag( $updated->error ); return; };
        ok( $updated->save_as_mozilla( $file, sqlite => $sqlite, rollback => 1 ), 'CLI updates the existing database' ) || do{ diag( $updated->error ); return; };
        check_value( $file, 'updated', 'Updated cookie survives disconnect' );
        my $dbh = connect_db( $file );
        my( $count ) = $dbh->selectrow_array( 'SELECT COUNT(*) FROM moz_cookies' );
        is( $count, 1, 'Updating the cookie does not create a duplicate' );
        $dbh->disconnect;
    };
};

# The import backend must depend on a completed read, not module availability.
# NOTE: Automatic import fallback and callback lifetime
subtest 'Automatic import fallback and callback lifetime' => sub
{
    my $file = "$dir/import.sqlite";
    ok( $jar->save_as_mozilla( $file, use_dbi => 1 ), 'Import fixture created' ) || BAIL_OUT( $jar->error );
    my $loaded = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
    ok( $loaded->load_as_mozilla( $file ), 'Automatic DBI import succeeds' ) || diag( $loaded->error );
    is( $loaded->length, 1, 'DBI returns the stored cookie' );
    ok( !$loaded->_error_callbacks( 'load_as_mozilla' ), 'Import cleanup callback removed on success' );

    SKIP:
    {
        skip( 'sqlite3 executable is not installed', 9 ) if( !$sqlite );
        my $fallback = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        my $required = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        my $explicit = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
        my $calls = 0;
        no warnings 'redefine';
        local *DBI::connect = sub{ $calls++; die( 'Injected DBI connection failure' ); };
        ok( $fallback->load_as_mozilla( $file ), 'Automatic import falls back to CLI' ) || diag( $fallback->error );
        is( $fallback->length, 1, 'Fallback returns the stored cookie' );
        ok( !$fallback->_error_callbacks( 'load_as_mozilla' ), 'Fallback removes the DBI cleanup callback' );
        ok( !defined( $required->load_as_mozilla( $file, use_dbi => 1 ) ), 'Mandatory DBI reports the failure' );
        like( $required->error->message, qr/Injected DBI connection failure/, 'Original connection diagnostic retained' );
        ok( !$required->_error_callbacks( 'load_as_mozilla' ), 'Failed import removes the cleanup callback' );
        ok( $explicit->load_as_mozilla( $file, sqlite => $sqlite ), 'Explicit CLI import succeeds' ) || diag( $explicit->error );
        is( $explicit->length, 1, 'Explicit CLI returns the stored cookie' );
        is( $calls, 2, 'Explicit CLI does not invoke DBI' );
    }

    my $dbh = connect_db( $file );
    $dbh->do( 'DELETE FROM moz_cookies' );
    $dbh->disconnect;
    my $empty = Cookie::Jar->new( autosave => 0, debug => $DEBUG );
    {
        no warnings 'redefine';
        local *File::Which::which = sub{ die( 'Unexpected CLI lookup after an empty DBI read' ); };
        ok( $empty->load_as_mozilla( $file ), 'An empty DBI result is a successful read' ) || diag( $empty->error );
    }
    is( $empty->length, 0, 'Empty database contains no cookies' );
    ok( !$empty->_error_callbacks( 'load_as_mozilla' ), 'Empty read removes the cleanup callback' );
};

done_testing();

__END__
