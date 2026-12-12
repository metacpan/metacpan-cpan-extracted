use 5.014002;

use Devel::CheckLib;
my %rados = (lib => 'rados', header => 'rados/librados.h');
my $prefix;
if (!check_lib(%rados) and !grep { /^(?:INC|LIBS)=/ } @ARGV) {
    ($prefix) = grep {
        check_lib(%rados, incpath => "$_/include", libpath => "$_/lib")
    } qw(/opt/homebrew /usr/local /opt/local);
}
if ($prefix) {
    print "Found librados under $prefix\n";
} else {
    check_lib_or_exit(%rados);
}

use ExtUtils::MakeMaker;
use Config;
use File::Copy;
use File::Spec;
use File::Which;
my $gnulike_p = which('gcc') && -e '/dev/null';
my $generated;
if ($gnulike_p) {
    eval {require C::Scan::Constants};
    if ($@) {
        if ($^O ne 'darwin' and
            $^O !~ m/bsd/) {
            warn "Loading C::Scan::Constants failed: $@";
        }
    } else {
        # looks like we're on something Gnu-like, attempt to find rados header file
        # and generate constants from it
        my ($inc) = map { /^INC=(.*)$/ } @ARGV;
        $inc //= $prefix ? "-I$prefix/include" : '';
        my @output = `echo '#include <rados/librados.h>' | $Config{cc} -E $inc -H -o /dev/null - 2>&1`;
        my ($path) = map { m!^\. (.*rados/librados\.h)$! } @output;
        goto FALLBACK if $? or !defined $path;
        my %seen;
        my @constants = grep {
            my $name = ref $_ ? $_->{name} : $_;
            $name =~ /^(?:CEPH|LIBRADOS)_\w+$/ and
            $name ne 'CEPH_LIBRADOS_H' and
            $name ne 'CEPH_RADOS_API' and
            !$seen{$name}++
        } C::Scan::Constants::extract_constants_from( $path );
        # suppress help to STDERR
        open SAVERR, ">&STDERR";
        open STDERR, ">/dev/null";
        my $ok = eval {
            C::Scan::Constants::write_constants_module( "Ceph::Rados", @constants );
            1;
        };
        open  STDERR, ">&SAVERR";
        close SAVERR;
        if (!$ok) {
            warn "Generating constants failed, using fallback: $@";
            unlink 'const-c.inc', 'const-xs.inc';
            goto FALLBACK;
        }
        $generated = 1;
    }
}
elsif (eval {require ExtUtils::Constant; 1}) {
    # If you edit these definitions to change the constants used by this module,
    # you will need to use the generated const-c.inc and const-xs.inc
    # files to replace their "fallback" counterparts before distributing your
    # changes.
    my @names = (qw(CEPH_OSD_TMAP_CREATE CEPH_OSD_TMAP_HDR CEPH_OSD_TMAP_RM
		 CEPH_OSD_TMAP_SET LIBRADOS_CREATE_EXCLUSIVE
		 LIBRADOS_CREATE_IDEMPOTENT LIBRADOS_LOCK_FLAG_RENEW
		 LIBRADOS_OP_FLAG_EXCL LIBRADOS_OP_FLAG_FAILOK
		 LIBRADOS_SNAP_DIR LIBRADOS_SNAP_HEAD LIBRADOS_SUPPORTS_WATCH
		 LIBRADOS_VERSION_CODE LIBRADOS_VER_EXTRA LIBRADOS_VER_MAJOR
		 LIBRADOS_VER_MINOR),
              {name=>"LIBRADOS_CMPXATTR_OP_EQ", macro=>"1"},
              {name=>"LIBRADOS_CMPXATTR_OP_GT", macro=>"1"},
              {name=>"LIBRADOS_CMPXATTR_OP_GTE", macro=>"1"},
              {name=>"LIBRADOS_CMPXATTR_OP_LT", macro=>"1"},
              {name=>"LIBRADOS_CMPXATTR_OP_LTE", macro=>"1"},
              {name=>"LIBRADOS_CMPXATTR_OP_NE", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_BALANCE_READS", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_IGNORE_CACHE", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_IGNORE_OVERLAY", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_LOCALIZE_READS", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_NOFLAG", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_ORDER_READS_WRITES", macro=>"1"},
              {name=>"LIBRADOS_OPERATION_SKIPRWLOCKS", macro=>"1"});
  ExtUtils::Constant::WriteConstants(
      NAME         => 'Ceph::Rados',
      NAMES        => \@names,
      DEFAULT_TYPE => 'IV',
      C_FILE       => 'const-c.inc',
      XS_FILE      => 'const-xs.inc',
  );
}

# we don't want to blow up on missing const files, ever
FALLBACK:
# modules left by an earlier run may not match the const files
unlink glob 'lib/Ceph/Rados/Constants/C/*.pm' unless $generated;
foreach my $file ('const-c.inc', 'const-xs.inc') {
    if (!-e $file) {
        my $fallback = File::Spec->catfile('fallback', $file);
        copy ($fallback, $file) or die "Can't copy $fallback to $file: $!";
    }
}

# See lib/ExtUtils/MakeMaker.pm for details of how to influence
# the contents of the Makefile that is written.
WriteMakefile(
    NAME              => 'Ceph::Rados',
    VERSION_FROM      => 'lib/Ceph/Rados.pm', # finds $VERSION
    CONFIGURE_REQUIRES  => {
        'Devel::CheckLib'       => 0,
        'ExtUtils::MakeMaker'   => 0,
        'File::Which'           => 0,
        ($gnulike_p ?
       ('C::Scan::Constants'    => 0) :
       ('ExtUtils::Constant'    => 0)
        ),
    }, # e.g., Module::Name => 1.1
    TEST_REQUIRES     => {
        'Test::More'        => 0,
        'Test::Exception'   => 0,
        'Test::SharedFork'  => 0,
        'Data::Dumper'      => 0,
    },
    ABSTRACT_FROM     => 'lib/Ceph/Rados.pm', # retrieve abstract from module
    AUTHOR            => 'Alex <alex@openimp.com>',
    LICENSE           => 'perl_5',
    LIBS              => [$prefix ? "-L$prefix/lib -lrados" : '-lrados'], # e.g., '-lm'
    DEFINE            => '', # e.g., '-DHAVE_SOMETHING'
    INC               => $prefix ? "-I. -I$prefix/include" : '-I.', # e.g., '-I. -I/usr/include/other'
	# Un-comment this if you add C files to link with later:
    # OBJECT            => '$(O_FILES)', # link all the C files too
);

sub MY::postamble {
    return "\$(XS_FILES): ".join(" ", <XS/*.xs>)."\n\ttouch \$(XS_FILES)";
}
