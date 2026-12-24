#!/usr/local/bin/perl
##----------------------------------------------------------------------------
## Module::Generic - t/load_class.t
## Tests for the _load_class method in Module::Generic
##----------------------------------------------------------------------------
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Test::More;
    use File::Spec ();
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;

BEGIN
{
    require_ok( 'Module::Generic' ) or BAIL_OUT( "Cannot load Module::Generic" );
};

my $o = Module::Generic->new( debug => $DEBUG );
no warnings 'Module::Generic';
my $rv = $o->_load_class( 'File::Spec', { version => '999.0' } );
ok( !defined( $rv ), 'Reject an insufficient version of an externally loaded class' );
like( "" . $o->error, qr/999\.0/, 'Report the required version' );
is( $o->_load_class( 'File::Spec', { version => 0, no_import => 1 } ), 'File::Spec', 'Accept a satisfiable version after failure' );
my @rv = $o->_load_class( 'File::Spec', { version => '999.0' } );
is( scalar( @rv ), 0, 'Version failure returns an empty list in list context' );

# Load a real module via require without adding a fixture file to the distribution.
my $source = <<'PERL';
package MGLoadClassFixture;
our $VERSION = 'v1.2.3';
our @imports;
sub import
{
    my $class = shift( @_ );
    push( @imports, [ scalar( caller ), @_ ] );
    return;
}
1;
PERL
my $loads = 0;
my $initial_source = $source;
$initial_source =~ s/MGLoadClassFixture/MGLoadClassInitialFixture/g;
local @INC = ( sub
{
    my( $hook, $file ) = @_;
    return( \$initial_source ) if( $file eq 'MGLoadClassInitialFixture.pm' );
    return unless( $file eq 'MGLoadClassFixture.pm' );
    $loads++;
    return( \$source );
}, @INC );

is( $o->_load_class( 'MGLoadClassInitialFixture', { version => 'v1.2.3' } ), 'MGLoadClassInitialFixture', 'Accept a satisfiable version on initial load' );
is_deeply( \@MGLoadClassInitialFixture::imports, [[ 'main' ]], 'Perform the initial default import even if it returns undef' );
is( $o->_load_class( 'MGLoadClassInitialFixture', { version => 'v1.2.3' } ), 'MGLoadClassInitialFixture', 'Accept the already loaded class' );
is( scalar( @MGLoadClassInitialFixture::imports ), 1, 'Do not repeat the default import' );

$rv = $o->_load_class( 'MGLoadClassFixture', 'bad', { version => 'v1.2.4' } );
ok( !defined( $rv ), 'Reject an insufficient version on initial load' );
is( $loads, 1, 'The module was loaded by require' );
is( scalar( @MGLoadClassFixture::imports ), 0, 'Do not import on version failure' );
is( $o->_load_class( 'MGLoadClassFixture', { version => 'v1.2.3' } ), 'MGLoadClassFixture', 'Accept the exact version on a subsequent call' );
is( $o->_load_class( 'MGLoadClassFixture', { version => 'v1.2.0' } ), 'MGLoadClassFixture', 'Accept a lower version requirement' );
is( $o->_load_class( 'MGLoadClassFixture' ), 'MGLoadClassFixture', 'Accept a cached class without a version requirement' );
is( scalar( @MGLoadClassFixture::imports ), 0, 'Do not repeat default imports for an already loaded class' );
$rv = $o->_load_class( 'MGLoadClassFixture', 'bad', { version => 'v2.0.0' } );
ok( !defined( $rv ), 'Reject a higher requirement after cached success' );
is( scalar( @MGLoadClassFixture::imports ), 0, 'No import on cached version failure' );
is( $loads, 1, 'Do not require the module again' );

is( $o->_load_class( 'MGLoadClassFixture', 'ignored', { no_import => 1, version => 'v1.2.3' } ), 'MGLoadClassFixture', 'Respect no_import on a cached class' );
is( scalar( @MGLoadClassFixture::imports ), 0, 'No symbols imported with no_import' );
my $argument = "a'b\\c";
my $ref = { a => 1 };
is( $o->_load_class( 'MGLoadClassFixture', $argument, $ref, '0', { caller => 'MGLoadClassCaller', version => 'v1.2.3' } ), 'MGLoadClassFixture', 'Import explicit arguments in the requested package' );
is_deeply( $MGLoadClassFixture::imports[-1], [ 'MGLoadClassCaller', $argument, $ref, '0' ], 'Preserve import arguments and caller context' );
is( $MGLoadClassFixture::imports[-1]->[2], $ref, 'Preserve reference identity' );
is( $o->_load_class( 'MGLoadClassFixture', { force => 1, no_import => 1, version => 'v1.2.3' } ), 'MGLoadClassFixture', 'Respect no_import on forced loading path' );
is( scalar( @MGLoadClassFixture::imports ), 1, 'No extra import on forced loading path' );
is( $loads, 1, 'Force does not bypass Perl require cache' );
$rv = $o->_load_class( 'MGLoadClassFixture', { force => 1, version => 'v9.0.0' } );
ok( !defined( $rv ), 'Force does not bypass version validation' );

{
    local $MGLoadClassFixture::VERSION = 'v1.0.0';
    $rv = $o->_load_class( 'MGLoadClassFixture', { version => 'v1.2.3' } );
    ok( !defined( $rv ), 'Recheck the actual version after a successful earlier check' );
    is( $o->_load_class( 'MGLoadClassFixture', { version => 'v1.0.0' } ), 'MGLoadClassFixture', 'Accept the changed version' );
}
is( $o->_load_class( 'MGLoadClassFixture', { version => 'v1.2.3' } ), 'MGLoadClassFixture', 'Accept the restored version' );
foreach my $version ( undef, '', 'not-a-version' )
{
    $rv = $o->_load_class( 'MGLoadClassFixture', { version => $version } );
    ok( !defined( $rv ), 'Reject an invalid version requirement' );
}
{
    local *MGLoadClassFixture::VERSION = sub{ die( "VERSION exception\n" ) };
    $rv = $o->_load_class( 'MGLoadClassFixture', { version => 'v1.2.3' } );
    ok( !defined( $rv ), 'Trap exceptions from custom VERSION methods' );
    like( "" . $o->error, qr/VERSION exception/, 'Preserve the original version exception' );
}
{
    no warnings qw( once redefine );
    local *MGLoadClassFixture::import = sub{ die( "Import exception\n" ) };
    $rv = $o->_load_class( 'MGLoadClassFixture', 'bad', { version => 'v1.2.3' } );
    ok( !defined( $rv ), 'Trap import exceptions on the cached path' );
    like( "" . $o->error, qr/Import exception/, 'Preserve the original import exception' );
}
$rv = $o->_load_class( 'MGLoadClassMissingFixture', { version => 0 } );
ok( !defined( $rv ), 'Report a missing module' );
$rv = $o->_load_class( 'MGLoadClassFixture', { caller => 'bad; package main' } );
ok( !defined( $rv ), 'Reject an invalid caller package' );
$rv = $o->_load_class( 'bad; package main' );
ok( !defined( $rv ), 'Reject an invalid class name' );

done_testing();

__END__
