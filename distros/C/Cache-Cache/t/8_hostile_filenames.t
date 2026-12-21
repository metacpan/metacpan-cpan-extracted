#!/usr/bin/perl -w

# Files placed in the cache tree by someone else must never have their names
# interpreted as anything but names.  See CVE-2026-151779: a file named
# "x;cmd>out|" used to be run through the shell by the two-argument open in
# Cache::FileBackend::_Read_File.

use strict;
use Test::More;
use File::Path qw( mkpath );
use File::Spec;
use File::Temp qw( tempdir );

use Cache::FileCache;

plan skip_all => "hostile filenames need a Unix-like filesystem"
  if $^O eq 'MSWin32';

sub walk_does_not_run_filename_ok
{
  my ( $method ) = @_;

  my $root = tempdir( CLEANUP => 1 );
  my $dir  = File::Spec->catdir( $root, 'ns', 'x', ';', 'e' );

  mkpath( $dir );

  my $evil = File::Spec->catfile( $dir, 'x;echo>pwned|' );
  open( my $fh, '>', $evil ) or die "can't create $evil: $!";
  close( $fh );

  my $cache = Cache::FileCache->new( { cache_root => $root,
                                       namespace  => 'ns' } );

  require Cwd;
  my $cwd = Cwd::getcwd( );
  chdir( $root ) or die "can't chdir to $root: $!";

  eval { $cache->$method( ) };

  chdir( $cwd ) or die "can't chdir back to $cwd: $!";

  ok( ! -e File::Spec->catfile( $root, 'pwned' ),
      "$method does not run a filename found in the cache tree" );
}

sub walk_ignores_foreign_file_ok
{
  my ( $name ) = @_;

  my $root = tempdir( CLEANUP => 1 );
  my $dir  = File::Spec->catdir( $root, 'ns', split( //, substr( $name, 0, 3 ) ) );

  mkpath( $dir );

  my $foreign = File::Spec->catfile( $dir, $name );
  open( my $fh, '>', $foreign ) or die "can't create $foreign: $!";
  print $fh "not a frozen cache entry\n";
  close( $fh );

  my $cache = Cache::FileCache->new( { cache_root => $root,
                                       namespace  => 'ns' } );

  $cache->set( 'mine', 'value' );

  is_deeply( [ $cache->get_keys( ) ], [ 'mine' ],
             "get_keys skips foreign file '$name'" );

  $cache->purge( );

  ok( -e $foreign, "purge leaves foreign file '$name' alone" );
}

sub clear_does_not_follow_symlink_ok
{
  my ( $link_name ) = @_;

  my $root   = tempdir( CLEANUP => 1 );
  my $victim = tempdir( CLEANUP => 1 );

  my $precious = File::Spec->catfile( $victim, 'precious' );
  open( my $fh, '>', $precious ) or die "can't create $precious: $!";
  close( $fh );

  my $cache = Cache::FileCache->new( { cache_root => $root,
                                       namespace  => 'ns' } );

  $cache->set( 'mine', 'value' );

  symlink( $victim, File::Spec->catfile( $root, 'ns', $link_name ) )
    or die "can't symlink: $!";

  $cache->clear( );

  ok( -e $precious, "clear does not follow symlink '$link_name'" );
}

clear_does_not_follow_symlink_ok( 'evil' );

walk_does_not_run_filename_ok( 'purge' );
walk_does_not_run_filename_ok( 'size' );
walk_does_not_run_filename_ok( 'get_keys' );

walk_ignores_foreign_file_ok( 'not-a-key' );
walk_ignores_foreign_file_ok( 'ABCDEF0123456789ABCDEF0123456789ABCDEF01' );
walk_ignores_foreign_file_ok( ( 'a' x 40 ) . '.tmp' );

done_testing;
