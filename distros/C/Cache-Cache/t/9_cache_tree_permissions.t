#!/usr/bin/perl -w

# When the directory umask says that nobody else may write to the cache
# tree, the backend must not trust a tree that somebody else could have
# written to.

use strict;
use Test::More;
use File::Spec;
use File::Temp qw( tempdir );

use Cache::FileCache;

plan skip_all => "permission checks need a Unix-like filesystem"
  if $^O eq 'MSWin32';

sub new_cache
{
  my ( $root, $umask ) = @_;

  return Cache::FileCache->new( { cache_root      => $root,
                                  namespace       => 'ns',
                                  directory_umask => $umask } );
}

sub mode_of
{
  my ( $path ) = @_;

  return ( stat( $path ) )[2] & 07777;
}

sub default_umask_is_private_ok
{
  my $root  = tempdir( CLEANUP => 1 );
  my $cache = Cache::FileCache->new( { cache_root => $root,
                                       namespace  => 'ns' } );

  $cache->set( 'k', 'v' );

  is( sprintf( '%04o', mode_of( File::Spec->catdir( $root, 'ns' ) ) & 077 ),
      '0000', "by default, cache directories are private" );
}

sub open_directory_is_tightened_ok
{
  my ( $umask, $start_mode, $expected_mode ) = @_;

  my $root  = tempdir( CLEANUP => 1 );
  my $cache = new_cache( $root, $umask );

  $cache->set( 'k', 'v' );

  my $ns = File::Spec->catdir( $root, 'ns' );
  chmod( $start_mode, $ns ) or die "can't chmod $ns: $!";

  is( $cache->get( 'k' ), 'v', "entry readable after chmod" );

  is( sprintf( '%04o', mode_of( $ns ) ), sprintf( '%04o', $expected_mode ),
      sprintf( "umask %03o turns our %04o directory into %04o",
               $umask, $start_mode, $expected_mode ) );
}

sub foreign_directory_is_refused_ok
{
  my ( $umask, $method, @args ) = @_;

  my $root  = tempdir( CLEANUP => 1 );
  my $cache = new_cache( $root, $umask );

  $cache->set( 'k', 'v' );

  no warnings 'redefine';
  local *Cache::FileBackend::_Is_Trusted_Uid = sub { 0 };

  eval { $cache->$method( @args ) };

  like( $@, qr/owned by uid/,
        sprintf( "umask %03o: %s refuses a tree owned by someone else",
                 $umask, $method ) );
}

sub foreign_directory_is_allowed_ok
{
  my ( $umask, $method, @args ) = @_;

  my $root  = tempdir( CLEANUP => 1 );
  my $cache = new_cache( $root, $umask );

  $cache->set( 'k', 'v' );

  no warnings 'redefine';
  local *Cache::FileBackend::_Is_Trusted_Uid = sub { 0 };

  ok( eval { $cache->$method( @args ); 1 },
      sprintf( "umask %03o: %s accepts a tree owned by someone else",
               $umask, $method ) );
}

sub symlinked_entry_is_not_read_ok
{
  my ( $umask, $expected ) = @_;

  my $root  = tempdir( CLEANUP => 1 );
  my $cache = new_cache( $root, $umask );

  $cache->set( 'real',  'planted' );
  $cache->set( 'alias', 'original' );

  my $backend = $cache->_get_backend( );
  my $real    = $backend->_path_to_key( 'ns', 'real' );
  my $alias   = $backend->_path_to_key( 'ns', 'alias' );

  unlink( $alias ) or die "can't unlink $alias: $!";
  symlink( $real, $alias ) or die "can't symlink: $!";

  is( $cache->get( 'alias' ), $expected,
      sprintf( "umask %03o: get through a symlinked entry gives %s",
               $umask, defined $expected ? "'$expected'" : 'undef' ) );
}

default_umask_is_private_ok( );

open_directory_is_tightened_ok( 077, 0777, 0755 );
open_directory_is_tightened_ok( 022, 0777, 0755 );
open_directory_is_tightened_ok( 002, 0777, 0775 );
open_directory_is_tightened_ok( 077, 0700, 0700 );
open_directory_is_tightened_ok( 000, 0777, 0777 );

foreign_directory_is_refused_ok( 077, 'get', 'k' );
foreign_directory_is_refused_ok( 077, 'set', 'k2', 'v' );
foreign_directory_is_refused_ok( 022, 'get_keys' );
foreign_directory_is_refused_ok( 022, 'purge' );
foreign_directory_is_refused_ok( 022, 'clear' );

foreign_directory_is_allowed_ok( 002, 'get', 'k' );
foreign_directory_is_allowed_ok( 000, 'purge' );

symlinked_entry_is_not_read_ok( 077, undef );
symlinked_entry_is_not_read_ok( 000, 'planted' );

done_testing;
