#!/usr/bin/env perl
use strict;
use warnings;

use CPAN::Maker::Bootstrapper::Role::DistImporter;
use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::PP;
use Role::Tiny;
use Test::More;

{
  package Local::DistImporter;
  Role::Tiny->apply_roles_to_package( __PACKAGE__, 'CPAN::Maker::Bootstrapper::Role::DistImporter' );
}

my $dir = tempdir( CLEANUP => 1 );
make_path( File::Spec->catdir( $dir, 'lib', 'Foo' ) );
make_path( File::Spec->catdir( $dir, 't' ) );
my $meta = {
  'meta-spec' => { version => 2 },
  name => 'Foo-Bar', version => '1.2.3', abstract => 'fixture',
  author => ['Example'], license => ['perl_5'], release_status => 'stable',
  dynamic_config => JSON::PP::false,
  prereqs => { runtime => { requires => { 'JSON::PP' => '2.0' } } },
};
my %contents = (
  'META.json' => JSON::PP->new->canonical->encode($meta),
  'MANIFEST' => "META.json\nMANIFEST\nlib/Foo/Bar.pm\nt/basic.t\n",
  'lib/Foo/Bar.pm' => "package Foo::Bar;\n1;\n",
  't/basic.t' => "use Test::More;\n1;\n",
);
for my $name ( keys %contents ) {
  my $path = File::Spec->catfile( $dir, split m{/}, $name );
  open my $out, '>', $path or die $!;
  print {$out} $contents{$name};
  close $out;
}
my $importer = bless {}, 'Local::DistImporter';
my $plan = $importer->_inspect_distribution($dir);
is $plan->{distribution}{name}, 'Foo-Bar', 'distribution identity';
is $plan->{distribution}{version}, '1.2.3', 'version preserved';
is scalar @{ $plan->{files} }, 4, 'MANIFEST inventory';
my ($module) = grep { $_->{class} eq 'module' } @{ $plan->{files} };
is $module->{destination}, 'lib/Foo/Bar.pm.in', 'source module mapping';
is $plan->{prerequisites}{runtime}{requires}{'JSON::PP'}, '2.0', 'dependency constraint preserved';
my ($metadata) = grep { $_->{class} eq 'metadata' } @{ $plan->{files} };
is $metadata->{action}, 'translate-or-review', 'metadata not copied blindly';
my $before = $contents{'lib/Foo/Bar.pm'};
open my $in, '<', File::Spec->catfile( $dir, 'lib', 'Foo', 'Bar.pm' ) or die $!;
my $source_content = do { local $/; <$in> };
is $source_content, $before, 'inspection does not change source';
close $in;

# A tarball is inspected through the same contract as an extracted tree.
my $parent = tempdir( CLEANUP => 1 );
my $distdir = File::Spec->catdir( $parent, 'Foo-Bar-1.2.3' );
require File::Copy;
require File::Find;
File::Find::find( { wanted => sub {
  return if -d $File::Find::name;
  my $relative = File::Spec->abs2rel( $File::Find::name, $dir );
  my $destination = File::Spec->catfile( $distdir, $relative );
  my ($volume, $directories) = File::Spec->splitpath($destination);
  make_path($directories);
  File::Copy::copy( $File::Find::name, $destination ) or die $!;
}, no_chdir => 1 }, $dir );
my $tarball = File::Spec->catfile( $parent, 'Foo-Bar-1.2.3.tar.gz' );
my $original_dir = getcwd();
chdir $parent or die $!;
my $result = system( 'tar', '-czf', $tarball, 'Foo-Bar-1.2.3' );
is $result, 0, 'fixture tarball created';
chdir $original_dir or die $!;
my $archive_plan = $importer->_inspect_distribution($tarball);
is $archive_plan->{distribution}{name}, 'Foo-Bar', 'tarball metadata';
is scalar @{ $archive_plan->{files} }, 4, 'tarball inventory';

# Verify that archive sources survive beyond the inspection call.
my ($archive_module) = grep { $_->{class} eq 'module' } @{ $archive_plan->{files} };
ok -f $archive_module->{source}, 'archive source persists for installation';

# A mock installer checks the integration contract without writing a project.
{
  package Local::DistInstall;
  use Role::Tiny;
  Role::Tiny->apply_roles_to_package( __PACKAGE__, 'CPAN::Maker::Bootstrapper::Role::DistImporter' );
  sub get_args { return $_[0]->{source}; }
  sub get_dry_run { return $_[0]->{dry_run} // 0; }
  sub get_project_tarball { return 0; }
  sub _resolve_install_dir { return $_[0]->{install_dir} // q{/nonexistent}; }
  sub set_import_file_listing { $_[0]->{listing} = $_[1]; return; }
  sub _import_project {
    my ( $self, %args ) = @_;
    $self->{install_args} = \%args;
    $self->{sources_present_during_install} = !grep { !-f $_->{source} } @{ $self->{listing}{files} };
    return 0;
  }
}
my $installation = bless { source => $tarball }, 'Local::DistInstall';
{
  open my $sink, '>', File::Spec->devnull or die $!;
  local *STDOUT = $sink;
  is $installation->cmd_import_dist, 0, 'installation dispatched';
}
is $installation->{install_args}{module}, 'Foo::Bar', 'legacy installer module argument';
is scalar @{ $installation->{listing}{files} }, 2, 'only importable source files forwarded';
ok $installation->{sources_present_during_install}, 'extracted sources exist during installer call';
my ($installed_module) = grep { $_->{class} eq 'module' } @{ $installation->{listing}{files} };
is $installed_module->{destination}, 'lib/Foo/Bar.pm.in', 'module uses rendered source name';
my $dry_run = bless { source => $dir, dry_run => 1 }, 'Local::DistInstall';
{
  open my $sink, '>', File::Spec->devnull or die $!;
  local *STDOUT = $sink;
  is $dry_run->cmd_import_dist, 0, 'read-only dry run';
}
ok !exists $dry_run->{install_args}, 'dry run never delegates installation';

done_testing;
1;
