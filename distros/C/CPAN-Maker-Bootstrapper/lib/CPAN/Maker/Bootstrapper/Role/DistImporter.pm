package CPAN::Maker::Bootstrapper::Role::DistImporter;

use strict;
use warnings;

use Archive::Tar;
use CPAN::Meta;
use Cwd qw(abs_path);
use Data::Dumper;
use English qw(-no_match_vars);
use File::Basename qw(basename);
use File::Spec;
use File::Temp;
use Role::Tiny;

our $VERSION = '2.6.3';

########################################################################
sub cmd_import_dist {
########################################################################
  my ($self)   = @_;
  my ($source) = $self->get_args;

  die "usage: import-dist distribution.tar.gz|directory\n"
    if !defined $source || $source eq q{};

  my $plan = $self->_inspect_distribution($source);
  print $self->_format_distribution_plan($plan);

  return 0
    if $self->get_dry_run;

  my $module_name = $plan->{distribution}{name};
  $module_name =~ s/-/::/gxsm;

  die sprintf "ERROR: distribution name '%s' cannot be represented as a module name\n", $plan->{distribution}{name}
    if $module_name !~ /\A[[:alpha:]]\w*(?:::[[:alpha:]]\w*)*\z/xsm;

  my @sources = grep { $_->{action} eq 'import' } @{ $plan->{files} };
  die "ERROR: no importable source files found\n"
    if !@sources;

  my $root    = $plan->{distribution}{root};
  my $listing = {
    files    => \@sources,
    packages => $plan->{packages},
  };

  $self->set_import_file_listing($listing);

  local $ENV{SYNTAX_CHECKING} = 'off';

  my $status = $self->_import_project(
    module       => $module_name,
    stub         => undef,
    import_paths => [$root],
    post_build   => sub {
      my ($directory) = @_;
      print $self->_compare_distribution_dependencies( $plan, $directory );
    },
  );

  return $status;
}

########################################################################
sub _inspect_distribution {
########################################################################
  my ( $self, $source ) = @_;

  die "ERROR: distribution input not found: $source\n"
    if !-e $source;

  my $root;
  my $extraction_guard;
  if ( -d $source ) {
    $root = abs_path($source);
  }
  else {
    # Retain the extraction directory until this inspection completes.
    $extraction_guard = File::Temp->newdir( CLEANUP => 1 );
    my $tmpdir  = "$extraction_guard";
    my $archive = Archive::Tar->new;
    die "ERROR: could not read archive: $source\n"
      if !$archive->read($source);

    my @members = $archive->get_files;
    my %top;
    for my $member (@members) {
      my $path = $member->full_path;
      die "ERROR: unsafe archive member: $path\n"
        if $path =~ m{\A/} || $path =~ m{(?:\A|/)\.\.(?:/|\z)} || $path =~ m{\\} || $path =~ m{\A\.\z};
      die "ERROR: archive member type not supported: $path\n"
        if !$member->is_file && !$member->is_dir;
      my ($first) = split m{/}, $path;
      $top{$first} = 1;
    }
    die "ERROR: archive must contain one distribution directory\n"
      if keys(%top) != 1;
    my ($directory) = keys %top;
    die "ERROR: archive must have a top-level directory\n"
      if !grep { $_->full_path =~ m{\A\Q$directory\E/} } @members;
    my $cwd = Cwd::getcwd();
    chdir $tmpdir or die "ERROR: chdir $tmpdir: $OS_ERROR\n";
    my $ok = $archive->extract;
    chdir $cwd or die "ERROR: chdir $cwd: $OS_ERROR\n";
    die "ERROR: extraction failed: $source\n" if !$ok;
    $root = File::Spec->catdir( $tmpdir, $directory );
    die "ERROR: extracted distribution directory missing\n" if !-d $root;
  }

  my $metadata_path;
  for my $candidate (qw(META.json META.yml)) {
    my $path = File::Spec->catfile( $root, $candidate );
    if ( -f $path ) {
      $metadata_path = $path;
      last;
    }
  }
  die "ERROR: distribution has no META.json or META.yml\n"
    if !$metadata_path;

  my $meta     = CPAN::Meta->load_file($metadata_path);
  my $manifest = File::Spec->catfile( $root, 'MANIFEST' );
  die "ERROR: distribution has no MANIFEST\n" if !-f $manifest;

  open my $fh, '<', $manifest or die "ERROR: cannot read MANIFEST: $OS_ERROR\n";
  my @files;
  my @warnings;
  my %seen;
  while ( my $line = <$fh> ) {
    $line =~ s/\r?\n\z//;
    next if $line eq q{} || $line =~ /\A#/;
    my ($path) = split /\s+/, $line, 2;
    die "ERROR: unsafe MANIFEST entry: $path\n"
      if $path =~ m{\A/} || $path =~ m{(?:\A|/)\.\.(?:/|\z)} || $path =~ m{\\};
    next if $seen{$path}++;
    my $full     = File::Spec->catfile( $root, split m{/}, $path );
    my $resolved = abs_path($full);
    if (!-f $full
      || -l $full
      || !defined $resolved
      || index( $resolved, "$root/" ) != 0 ) {
      push @warnings, "missing or unsupported MANIFEST file: $path";
      next;
    }
    my $class = 'resource';
    $class = 'module'   if $path =~ m{\Alib/.*\.pm\z};
    $class = 'test'     if $path =~ m{\A(?:t|xt)/};
    $class = 'script'   if $path =~ m{\A(?:bin|script)/};
    $class = 'metadata' if $path =~ m{\A(?:META\.(?:json|yml)|MANIFEST(?:\.SKIP)?|Makefile\.PL|Build\.PL)\z};
    my $destination = $path;
    if ( $class ne 'test' && $class ne 'metadata' ) {
      if ( $path =~ /[.](?:pm|pl|sh)\z/
        || ( -x $full && $path !~ /[.][^\/]+\z/ ) ) {
        $class = 'script'
          if $class eq 'resource' && $path !~ /[.]pm\z/;
        $destination .= '.in';
      }
    }
    push @files,
      {
      class       => $class,
      source      => $full,
      destination => $destination,
      import_root => $root,
      action      => $class eq 'metadata' ? 'translate-or-review' : 'import',
      };
  }
  close $fh or die "ERROR: closing MANIFEST: $OS_ERROR\n";

  my $prerequisites = $meta->effective_prereqs->as_string_hash;
  my ( $dependency_files, $dependency_warnings ) = $self->_map_distribution_prerequisites($prerequisites);
  push @warnings, @{$dependency_warnings};

  return {
    dependency_files => $dependency_files,
    distribution     => {
      name     => $meta->name,
      version  => $meta->version,
      abstract => $meta->abstract,
      root     => $root,
    },
    files             => \@files,
    packages          => {},
    prerequisites     => $prerequisites,
    warnings          => \@warnings,
    _extraction_guard => $extraction_guard,
  };
}

########################################################################
sub _map_distribution_prerequisites {
########################################################################
  my ( $self, $prerequisites ) = @_;

  my %files = (
    requires        => {},
    'test-requires' => {},
    recommends      => {},
    suggests        => {},
  );
  my @warnings;
  my %mapping = (
    runtime => {
      requires   => 'requires',
      recommends => 'recommends',
      suggests   => 'suggests',
    },
    test => { requires => 'test-requires' },
  );

  for my $phase ( sort keys %{$prerequisites} ) {
    for my $relationship ( sort keys %{ $prerequisites->{$phase} } ) {
      my $dependencies = $prerequisites->{$phase}{$relationship};
      my $target       = $mapping{$phase}{$relationship};
      if ( !$target ) {
        push @warnings, sprintf 'unsupported CPAN prerequisite category %s.%s; preserving in inspection plan',
          $phase, $relationship;
        next;
      }
      for my $module ( sort keys %{$dependencies} ) {
        $files{$target}{$module} = $dependencies->{$module};
      }
    }
  }

  return ( \%files, \@warnings );
}

########################################################################
sub _read_generated_dependencies {
########################################################################
  my ( $self, $directory, $filename ) = @_;

  my $path = File::Spec->catfile( $directory, $filename );
  return ( undef, sprintf 'missing generated manifest: %s', $filename )
    if !-f $path;

  open my $fh, '<', $path
    or return ( undef, sprintf 'cannot read %s: %s', $filename, $OS_ERROR );

  my %dependencies;
  while ( my $line = <$fh> ) {
    $line =~ s/\r?\n\z//xsm;
    next if $line =~ /\A\s*(?:[#]|\z)/xsm;

    if ( $line !~ /\A\s*[+]?([A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)*)\s+(.+?)\s*\z/xsm ) {
      close $fh;
      return ( undef, sprintf 'unrecognized dependency entry in %s: %s', $filename, $line );
    }

    $dependencies{$1} = $2;
  }
  close $fh
    or return ( undef, sprintf 'error closing %s: %s', $filename, $OS_ERROR );

  return ( \%dependencies, undef );
}

########################################################################
sub _compare_distribution_dependencies {
########################################################################
  my ( $self, $plan, $directory ) = @_;

  my @lines      = ('Dependency comparison (CMB manifests vs CPAN metadata):');
  my $incomplete = 0;

  for my $filename (qw(requires test-requires recommends suggests)) {
    my ( $actual, $error ) = $self->_read_generated_dependencies( $directory, $filename );
    push @lines, sprintf '  %s:', $filename;

    if ($error) {
      push @lines, sprintf '    INCOMPLETE: %s', $error;
      $incomplete = 1;
      next;
    }

    my $declared = $plan->{dependency_files}{$filename} // {};
    my @differences;
    for my $module ( sort keys %{$actual} ) {
      if ( !exists $declared->{$module} ) {
        push @differences, sprintf '    + %s %s', $module, $actual->{$module};
      }
      elsif ( $actual->{$module} ne $declared->{$module} ) {
        push @differences, sprintf '    ~ %s: CPAN %s; CMB %s', $module, $declared->{$module}, $actual->{$module};
      }
    }
    for my $module ( sort keys %{$declared} ) {
      if ( !exists $actual->{$module} ) {
        push @differences, sprintf '    - %s %s', $module, $declared->{$module};
      }
    }

    push @lines, @differences ? @differences : '    No discrepancies';
  }

  push @lines, '  + CMB only; - CPAN only; ~ different version requirement';
  push @lines, '  Findings are informational; inspect dynamic dependencies and version constraints.';
  push @lines, '  Comparison incomplete: some generated manifests could not be read.'
    if $incomplete;

  return join( "\n", @lines ) . "\n";
}

########################################################################
sub _format_distribution_plan {
########################################################################
  my ( $self, $plan ) = @_;
  my $dist  = $plan->{distribution};
  my @lines = ( sprintf 'Distribution: %s %s', $dist->{name}, $dist->{version} );
  for my $file ( @{ $plan->{files} } ) {
    push @lines, sprintf '%s [%s] %s -> %s', $file->{action}, $file->{class},
      File::Spec->abs2rel( $file->{source}, $dist->{root} ), $file->{destination};
  }
  for my $warning ( @{ $plan->{warnings} } ) {
    push @lines, "WARNING: $warning";
  }
  push @lines, 'Dependency file mapping (inspection only; not persisted):';
  for my $filename (qw(requires test-requires recommends suggests)) {
    for my $module ( sort keys %{ $plan->{dependency_files}{$filename} } ) {
      push @lines, sprintf '%s: %s %s', $filename, $module, $plan->{dependency_files}{$filename}{$module};
    }
  }
  push @lines, 'Prerequisites:', Data::Dumper->new( [ $plan->{prerequisites} ] )->Sortkeys(1)->Terse(1)->Dump;
  return join( "\n", @lines ) . "\n";
}

1;
