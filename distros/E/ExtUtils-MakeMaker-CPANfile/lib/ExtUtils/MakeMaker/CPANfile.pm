package ExtUtils::MakeMaker::CPANfile;

use strict;
use warnings;
use ExtUtils::MakeMaker ();
use File::Spec::Functions qw/catfile rel2abs/;
use Module::CPANfile;
use CPAN::Meta::Requirements;
use version;

our $VERSION = "0.13";

sub import {
  my $class = shift;
  my $orig = \&ExtUtils::MakeMaker::WriteMakefile;
  my $writer = sub {
    my %params = @_;

    # Do nothing if not called from Makefile.PL
    my ($caller, $file, $line) = caller;
    (my $root = rel2abs($file)) =~ s/Makefile\.PL$//i or return;

    if (my $file = eval { Module::CPANfile->load(catfile($root, "cpanfile")) }) {
      my $prereqs = $file->prereqs;

      # Runtime requires => PREREQ_PM
      _merge(
        \%params,
        _get($prereqs, 'runtime', 'requires'),
        'PREREQ_PM',
      );

      # Build requires => BUILD_REQUIRES / PREREQ_PM
      _merge(
         \%params,
         _get($prereqs, 'build', 'requires'),
         _eumm('6.56') ? 'BUILD_REQUIRES' : 'PREREQ_PM',
      );

      # Test requires => TEST_REQUIRES / BUILD_REQUIRES / PREREQ_PM
      _merge(
         \%params,
         _get($prereqs, 'test', 'requires'),
         _eumm('6.63_03') ? 'TEST_REQUIRES' :
         _eumm('6.56') ? 'BUILD_REQUIRES' : 'PREREQ_PM',
      );

      # Configure requires => CONFIGURE_REQUIRES / ignored
      _merge(
         \%params,
         _get($prereqs, 'configure', 'requires'),
         _eumm('6.52') ? 'CONFIGURE_REQUIRES' : undef,
      );

      # Add myself to configure requires (if possible).
      # A release's META already says which version it needs: keep that
      # when a user configures it, whatever version is installed there
      # (even if it is 0, which means any version).
      my $released_with = _released_with($root, \%params);
      _merge(
         \%params,
         _req('ExtUtils::MakeMaker::CPANfile' => defined $released_with ? $released_with : $VERSION),
         _eumm('6.52') ? 'CONFIGURE_REQUIRES' : undef,
      );

      # Set dynamic_config to 0 if not set explicitly
      if (!exists $params{META_ADD}{dynamic_config} &&
          !exists $params{META_MERGE}{dynamic_config}) {
          $params{META_MERGE}{dynamic_config} = 0;
      }

      # recommends, suggests, conflicts
      my $requires_2_0;
      for my $type (qw/recommends suggests conflicts/) {
          for my $phase (qw/configure build test runtime develop/) {
              my %tmp = %{$params{META_MERGE}{prereqs}{$phase} || {}};
              _merge(
                  \%tmp,
                  _get($prereqs, $phase, $type),
                  $type,
              );
              if ($tmp{$type}) {
                  $params{META_MERGE}{prereqs}{$phase} = \%tmp;
                  $requires_2_0 = 1;
              }
          }
      }
      if ($requires_2_0 && !_eumm('6.67_04')) {
          # EUMM < 6.67_04 removes all the prereqs if meta-spec is
          # specified in META_ADD/META_MERGE (RT#85406). Use meta-spec 1.4
          # keys instead, which only support runtime recommends/conflicts.
          my $tmp_prereqs = delete $params{META_MERGE}{prereqs};
          for my $type (qw/recommends conflicts/) {
              my $req = $tmp_prereqs->{runtime}{$type} or next;
              _merge($params{META_MERGE}, _hash2req($req), $type);
          }
      }
      elsif ($requires_2_0) { # for better recommends support
          # stash prereqs, which is already converted
          my $tmp_prereqs = delete $params{META_MERGE}{prereqs};

          require CPAN::Meta::Converter;
          for my $key (qw/META_ADD META_MERGE/) {
              next unless %{$params{$key} || {}};
              my $converter = CPAN::Meta::Converter->new($params{$key}, default_version => 1.4);
              $params{$key} = $converter->upgrade_fragment;
          }

          if ($params{META_MERGE}{prereqs}) {
              for my $phase (keys %{$tmp_prereqs || {}}) {
                  for my $rel (keys %{$tmp_prereqs->{$phase} || {}}) {
                     _merge(
                         $params{META_MERGE}{prereqs}{$phase} ||= {},
                         _hash2req($tmp_prereqs->{$phase}{$rel}),
                         $rel,
                     );
                  }
              }
          } else {
              $params{META_MERGE}{prereqs} = $tmp_prereqs;
          }
      }

      # XXX: better to use also META_MERGE when applicable?

      # As a small bonus, remove params that the installed version
      # of EUMM doesn't know, so that we can always write them
      # in Makefile.PL without caring about EUMM version.
      # (EUMM warns if it finds unknown parameters.)
      # As EUMM 6.17 is our prereq, we can safely ignore the keys
      # defined before 6.17.
      {
        last if _eumm('6.63_03');
        if (my $r = delete $params{TEST_REQUIRES}) {
          _merge(\%params, _hash2req($r), 'BUILD_REQUIRES');
        }
        last if _eumm('6.56');
        if (my $r = delete $params{BUILD_REQUIRES}) {
          _merge(\%params, _hash2req($r), 'PREREQ_PM');
        }

        last if _eumm('6.52');
        delete $params{CONFIGURE_REQUIRES};

        last if _eumm('6.47_01');
        delete $params{MIN_PERL_VERSION};

        last if _eumm('6.45_01');
        delete $params{META_ADD};
        delete $params{META_MERGE};

        last if _eumm('6.30_01');
        delete $params{LICENSE};
      }

      # EUMM < 7.05_01 doesn't support version ranges, and treats them
      # as 0. Use their minimum versions instead.
      if (!_eumm('7.05_01')) {
        for my $key (qw/PREREQ_PM BUILD_REQUIRES TEST_REQUIRES CONFIGURE_REQUIRES/) {
          my $hash = $params{$key} or next;
          $params{$key} = {
            map { $_ => _min_version($hash->{$_}, $_) } keys %$hash
          };
        }
      }
    } else {
        print "cpanfile is not available: $@\n";
        exit 0; # N/A
    }

    $orig->(%params);
  };
  {
    no warnings 'redefine';
    *main::WriteMakefile =
    *ExtUtils::MakeMaker::WriteMakefile = $writer;
  }
}

# A META is of the release being configured only when its version is the
# same as the one in WriteMakefile params. Otherwise it is a stale one
# (e.g. left from an older release in a checkout), and its version
# shouldn't be carried over to the next release.
sub _released_with {
  my ($root, $params) = @_;
  my $dist_version = _dist_version($params);
  return unless defined $dist_version;
  for my $file (map { catfile($root, $_) } qw/META.json META.yml/) {
    next unless -f $file;
    return eval {
      require CPAN::Meta;
      my $meta = CPAN::Meta->load_file($file);
      return unless _same_version($meta->version, $dist_version);
      $meta->effective_prereqs
        ->requirements_for('configure', 'requires')
        ->requirements_for_module('ExtUtils::MakeMaker::CPANfile');
    };
  }
  return;
}

# The version of the distribution, from VERSION or VERSION_FROM
# (relative to the current directory, as in EUMM).
sub _dist_version {
  my $params = shift;
  return $params->{VERSION} if defined $params->{VERSION};
  return unless defined $params->{VERSION_FROM};
  my $version = eval {
    require ExtUtils::MM_Unix;
    ExtUtils::MM_Unix->parse_version($params->{VERSION_FROM});
  };
  return if !defined $version or $version eq 'undef';
  $version;
}

sub _same_version {
  my ($x, $y) = @_;
  return unless defined $x && defined $y;
  return 1 if $x eq $y;
  eval { version->parse($x) == version->parse($y) } ? 1 : 0;
}

sub _eumm {
  my $version = shift;
  eval { ExtUtils::MakeMaker->VERSION($version) } ? 1 : 0;
}

sub _get {
  my $prereqs = shift;
  eval { $prereqs->requirements_for(@_) };
}

sub _req {
  my $requires = CPAN::Meta::Requirements->new;
  $requires->add_string_requirement(@_);
  $requires;
}

sub _hash2req {
  my $hash = shift;
  CPAN::Meta::Requirements->from_string_hash({
    map { $_ => _version($hash->{$_}, $_) } keys %{ $hash || {} }
  });
}

# An empty/undefined version means any version, and an unparsable one
# falls back to a version in the same way as in EUMM (7.12 and later).
# (CPAN::Meta::Requirements dies with an unparsable one, and older ones
# also with an empty one.)
sub _version {
  my ($version, $module) = @_;
  return '0' unless defined $version && length $version;
  $module = '' unless defined $module;
  return $version if eval {
    CPAN::Meta::Requirements->new->add_string_requirement($module => $version);
    1;
  };

  # A number such as "1e3" is converted to a decimal one silently,
  # and anything else to its leading digits (or 0) with a warning.
  no warnings qw/numeric uninitialized/;
  if ($version =~ m!^[-+]?[0-9]*\.?[0-9]+([eE][-+]?[0-9]+)?$!) {
    return sprintf "%f", $version;
  }
  my ($fallback) = $version =~ /^([0-9.]+)/;
  $fallback += 0;
  warn "Unparsable version '$version' for prerequisite $module treated as $fallback\n";
  "$fallback";
}

# Returns the minimum version of a version range, such as
# ">= 1.10, < 2.0" (1.10), "== 1.5" (1.5), or "> 1.0" (1.0, which
# is the closest one EUMM understands), or 0 if it has no minimum.
sub _min_version {
  my $version = _version(@_);
  return $version unless $version =~ /[\s<>=!,]/;

  my $min = 0;
  for my $part (split /\s*,\s*/, $version) {
    $min = $1 if $part =~ /^\s*(?:>=|==|>)\s*(\S+)\s*$/;
  }
  $min;
}

sub _merge {
  my ($params, $requires, $key) = @_;

  return unless $key && $requires;

  for my $module (keys %{ $params->{$key} || {} }) {
    $requires->add_string_requirement($module => _version($params->{$key}{$module}, $module));
  }
  my $new_hash = $requires->as_string_hash;
  return unless %$new_hash;

  $params->{$key} = $new_hash;
}

1;

__END__

=encoding utf-8

=head1 NAME

ExtUtils::MakeMaker::CPANfile - cpanfile support for EUMM

=head1 SYNOPSIS

    # Makefile.PL
    use ExtUtils::MakeMaker::CPANfile;
    
    WriteMakefile(
      NAME => 'Foo::Bar',
      AUTHOR => 'A.U.Thor <author@cpan.org>',
    );
    
    # cpanfile
    requires 'ExtUtils::MakeMaker' => '6.17';
    on test => sub {
      requires 'Test::More' => '0.88';
    };

=head1 DESCRIPTION

ExtUtils::MakeMaker::CPANfile loads C<cpanfile> in your distribution
and modifies parameters for C<WriteMakefile> in your Makefile.PL.
Just use it instead of L<ExtUtils::MakeMaker> (which should be
loaded internally), and prepare C<cpanfile>.

As of version 0.03, ExtUtils::MakeMaker::CPANfile also removes
WriteMakefile parameters that the installed version of
ExtUtils::MakeMaker doesn't know, to avoid warnings.

=head1 LIMITATION

=head2 complex version ranges

ExtUtils::MakeMaker supports version ranges (such as
C<< >= 1.10, < 2.0 >>) since 7.05_01. With an older version of
ExtUtils::MakeMaker, version ranges in WriteMakefile parameters
(including those from C<cpanfile>) are replaced with their minimum
versions (or C<0> if they have none), and the rest of the ranges
are simply ignored.

=head2 dynamic config

Strictly speaking, C<cpanfile> is a Perl script, and may have some
conditions in it. That said, you don't need to run Makefile.PL
to determine prerequisites in most cases. Hence, as of 0.06,
ExtUtils::MakeMaker::CPANfile sets C<dynamic_config> to false
by default. If you do need a CPAN installer to run Makefile.PL
to customize prerequisites dynamically, set C<dynamic_config>
to true explicitly (via META_ADD/META_MERGE).

=head1 FOR MODULE AUTHORS

Though the minimum version requirement of ExtUtils::MakeMaker is
arbitrary set to 6.17 (the one bundled in Perl 5.8.1), you need
at least EUMM 6.52 (with CONFIGURE_REQUIRES support) when you
release a distribution.

=head1 LICENSE

Copyright (C) Kenichi Ishigaki.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

Kenichi Ishigaki E<lt>ishigaki@cpan.orgE<gt>

=cut

