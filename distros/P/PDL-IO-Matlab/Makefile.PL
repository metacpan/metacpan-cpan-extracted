use 5.006;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;
use Devel::CheckLib qw(check_lib);

# Makefile has targets 'cleanall' and 'distcleanall'.
# These do clean and distclean in both module distribution
# toplevel and in $matio_top_level.

my ($matio_top_level, $inc, $libs) = ('./matio-1.5.30', '', '');
my @c_objects = map "$_\$(OBJ_EXT)", qw(extra_matio convert_matvar_pdl matvar_to_sv);
my $object = join ' ', 'Matlab$(OBJ_EXT)', @c_objects;

sub pkg_run {
  my ($pkg, $flag) = @_;
  return unless my $out = `pkg-config $pkg $flag`;
  chomp $out;
  $out;
}

if (check_lib(lib => 'hdf5')) {
  $libs .= ' -lhdf5';
  $inc .= ' -DHAVE_HDF5=1';
  print "Found HDF5\n";
} else {
  my $this_inc = (
    eval {require PkgConfig; join ' ', PkgConfig->find('hdf5')->get_cflags} ||
    eval {require ExtUtils::PkgConfig; ExtUtils::PkgConfig->cflags('hdf5')} ||
    pkg_run(qw(hdf5 --cflags)) ||
    ''
  );
  $inc .= ' '.$this_inc.' -DHAVE_HDF5=1' if $this_inc;
  $libs .= ' '.(
    eval {require PkgConfig; join ' ', PkgConfig->find('hdf5')->get_ldflags} ||
    eval {require ExtUtils::PkgConfig; ExtUtils::PkgConfig->libs('hdf5')} ||
    pkg_run(qw(hdf5 --libs)) ||
    '-lhdf5'
  );
  print "Not found HDF5; got inc=($inc) libs=($libs)\n";
}

if (check_lib(lib => 'matio')) {
  $libs .= ' -lmatio';
  print "Found matio\n";
} elsif (
  my $this_inc = (
    eval {require PkgConfig; join ' ', PkgConfig->find('matio')->get_cflags} ||
    eval {require ExtUtils::PkgConfig; ExtUtils::PkgConfig->cflags('matio')} ||
    pkg_run(qw(matio --cflags)) ||
    ''
  )
) {
  $inc .= ' '.$this_inc;
  $libs .= ' '.(
    eval {require PkgConfig; join ' ', PkgConfig->find('matio')->get_ldflags} ||
    eval {require ExtUtils::PkgConfig; ExtUtils::PkgConfig->libs('matio')} ||
    pkg_run(qw(matio --libs)) ||
    '-lmatio'
  );
  print "Found matio with pkg; got inc=($inc) libs=($libs)\n";
} else {
  $inc .= " -I$matio_top_level/src";
  print "Not found matio; got inc=($inc) libs=($libs)\n";
  $object .= ' matio_obj$(OBJ_EXT)';
  if ( not -e "$matio_top_level/src/matio_pubconf.h" ) {
    print "Makefile.PL: running configure in $matio_top_level\n";
    system "cd $matio_top_level; ./configure";
  }
}

my $matlab_package = ['matlab.pd', 'Matlab', 'PDL::IO::Matlab'];
my %hash = pdlpp_stdargs($matlab_package);

my %more_items = (
    AUTHOR              => q{John Lapeyre <jlapeyre@cpan.org>},
    ABSTRACT_FROM       => 'matlab.pd',
    OBJECT              => $object,
    LIBS => [ '-lz' ],
    CONFIGURE_REQUIRES => {
        'Devel::CheckLib' => '1.14',
        'ExtUtils::MakeMaker' => '6.64', # TEST_REQUIRES
        'PDL' => '2.097',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88', # done_testing
        'Test::PDL' => '0.21',
    },
    PREREQ_PM => {
        'PDL' => '2.097',
    },
    # note the file below that matio Makefile fails to clean.
    clean               => { FILES => ' PDL-IO-Matlab-* Matlab.* tst.mat testf.mat ' . 
                                 $matio_top_level . '/test/atconfig' },
);
%hash = (%hash, %more_items);
$hash{INC} .= $inc;
$hash{LIBS}[0] .= $libs;

sub MY::postamble {   qq{

Matlab\$(OBJ_EXT) @c_objects: matlab_pdl.h

matio_obj\$(OBJ_EXT):
	cd $matio_top_level; \$(MAKE)
	ld -r -o matio_obj\$(OBJ_EXT) $matio_top_level/src/.libs/*\$(OBJ_EXT)

cleanall: clean
	cd $matio_top_level; \$(MAKE) clean

distcleanall: distclean
	cd $matio_top_level; \$(MAKE) distclean

}  . pdlpp_postamble($matlab_package)};

$hash{META_MERGE} = {
  "meta-spec" => { version => 2 },
  prereqs => {
    runtime => { recommends => { 'PDL::CCS' => '1.24.1' } }, # to read sparse arrays
  },
  resources => {
    bugtracker  => {web=>'https://github.com/PDLPorters/PDL-IO-Matlab/issues'},
    repository  => {
       url => 'git://github.com/PDLPorters/PDL-IO-Matlab.git',
       type => 'git',
       web => 'https://github.com/PDLPorters/PDL-IO-Matlab',
    },
    x_IRC => 'irc://irc.perl.org/#pdl',
  },
};

WriteMakefile( %hash );

if (exists $ARGV[0] && $ARGV[0] eq 'README.pod') {
  print STDERR "Writing README.pod\n";
  open README, '>', 'README.pod'  or die "Couldn't open README.pod";
  foreach my $mod  ('Matlab.pm') {
      open MOD, $mod or die "Couldn't open main module";
      while (<MOD>)
      {
          if (/^=/../^=cut/)
          { print README; }
      }
      close(MOD);
  }
  close(README);
}
