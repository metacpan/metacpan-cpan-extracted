package CPAN::Maker::Bootstrapper::Role::Provides;

use strict;
use warnings;

use English qw(-no_match_vars);
use File::Find;
use Scalar::Util qw(reftype);

use CLI::Simple::Constants qw(:booleans);
use Role::Tiny;

########################################################################
sub cmd_provides {
########################################################################
  my ($self) = @_;

  my %provides;

  if ( -f 'buildspec.yml' ) {
    require YAML::Tiny;

    my $buildspec = YAML::Tiny::LoadFile('buildspec.yml');
    my $explicit  = $buildspec->{provides} // [];

    die "ERROR: buildspec.yml provides must be a list of package names\n"
      if !ref $explicit || reftype($explicit) ne 'ARRAY';

    foreach my $module ( @{$explicit} ) {
      die "ERROR: invalid package name in buildspec.yml provides\n"
        if !defined $module || ref $module || $module !~ /\A[A-Za-z_]\w*(?:::\w+)*\z/xsm;

      $provides{$module} = 1;
    }
  }

  find(
    { no_chdir => $TRUE,
      wanted   => sub {
        my $file = $File::Find::name;

        return
          if !-f $file;

        return
          if $file !~ /[.]pm[.]in$/xsm;

        my $module = $file;

        $module =~ s{^lib/}{}xsm;
        $module =~ s{[.]pm[.]in$}{}xsm;
        $module =~ s{/}{::}gxsm;

        $provides{$module} = 1;

        return;
      },
    },
    'lib'
  );

  if (%provides) {
    print {*STDOUT} join( "\n", sort keys %provides ), "\n";
  }

  return $SUCCESS;
}

1;
