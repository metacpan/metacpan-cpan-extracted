use strict;
use Config;
use ExtUtils::MakeMaker;

my $inventory = require "./binaries.pl";
my ($major) = split /\./, $inventory->{version};
my $name = "alien-tclsh$major";
my $exe = "$name$Config{_exe}";

sub platform {
   my $arch = $Config{archname};

   if ($^O eq "darwin") {
      return "darwin-universal" if $Config{ptrsize} == 8 && $arch !~ /powerpc|ppc/i;
   } elsif ($^O eq "MSWin32") {
      return "mswin32-x86_64" if $arch =~ /(?:x64|x86_64|amd64)/i;
      return "mswin32-x86"    if $arch =~ /(?:x86|i[3-6]86)/i;
   } elsif ($^O eq "linux" && $arch !~ /musl/) {
      return "linux-x86_64"  if $arch =~ /^x86_64-/ && $Config{ptrsize} == 8;
      return "linux-aarch64" if $arch =~ /^(?:aarch64|arm64)-/ && $Config{ptrsize} == 8;
      return "linux-riscv64" if $arch =~ /^riscv64-/ && $Config{ptrsize} == 8;
   }

   die "Alien::Tclsh: unsupported platform $^O/$arch\n";
}

sub load_binary {
   my $file = shift;

   open my $fh, "<:raw", $file or die "$file: $!\n";
   local $/;
   <$fh>
}

sub save_binary {
   my ($file, $data) = @_;

   require File::Temp;

   my ($dir) = $file =~ m{^(.*)/[^/]+$};
   my ($fh, $tmp) = File::Temp::tempfile (DIR => $dir, UNLINK => 1);
   binmode $fh;
   print $fh $data or die "$tmp: $!\n";
   close $fh or die "$tmp: $!\n";
   rename $tmp, $file or die "rename $tmp to $file: $!\n";
}

sub unpack_binary {
   my $gz = shift;

   require IO::Uncompress::Gunzip;

   IO::Uncompress::Gunzip::gunzip (\$gz => \my $data, Transparent => 0, Strict => 1)
      or die "Invalid gzip archive: $IO::Uncompress::Gunzip::GunzipError\n";

   $data
}

sub verify_binary {
   my ($data, $digest) = @_;

   require Digest::SHA;

   Digest::SHA::sha384_hex ($data) eq $digest
      or die "Alien::Tclsh: SHA-384 mismatch (expected $digest)\n";
}

sub filename {
   my $platform = shift;
   my $digest = $inventory->{binaries}{$platform}
      or die "Alien::Tclsh: no binary for $platform\n";

   "$name-$platform-$digest"
}

sub stage_binary {
   my $dir = shift;

   my $platform = platform;
   my $digest = $inventory->{binaries}{$platform};
   my $file = "prebuilt/" . filename $platform;
   my $data;

   if (-f $file) {
      $data = load_binary $file;
   } elsif (-f "$file.gz") {
      $data = unpack_binary load_binary "$file.gz";
   } else {
      $ENV{ALIEN_TCLSH_NO_DOWNLOAD}
         and die "Alien::Tclsh: missing $file (downloads disabled)\n";

      require HTTP::Tiny;

      my $url = "https://alien-tclsh.schmorp.de/alien-tclsh/" . filename ($platform) . ".gz";
      print "Downloading $url\n";

      my $res = HTTP::Tiny->new (verify_SSL => 1, max_size => 64 * 1024 * 1024)->get ($url);
      $res->{success}
         or die "$url: $res->{status} $res->{reason}\n";

      $data = unpack_binary $res->{content};
      verify_binary $data, $digest;

      mkdir "prebuilt";
      save_binary $file, $data;
   }

   verify_binary $data, $digest;
   require File::Path;
   File::Path::make_path ($dir);
   save_binary "$dir/$exe", $data;
   chmod 0755, "$dir/$exe" or die "chmod $dir/$exe: $!\n";
}

sub dist_prebuilt {
   my $dir = shift;

   open my $fh, "<", "$dir/MANIFEST" or die "$dir/MANIFEST: $!\n";
   my @manifest = <$fh>;
   close $fh;

   for (@manifest) {
      if (m{^(prebuilt/\Q$name\E-([a-z0-9_-]+)-([0-9a-f]{96}))(?=\s|$)}) {
         my ($file, $platform, $digest) = ($1, $2, $3);
         $inventory->{binaries}{$platform} eq $digest or die "$file: not in binary inventory\n";
         verify_binary +(load_binary "$dir/$file"), $digest;

         system "pigz", "-11", "-n", "-k", "--", "$dir/$file"
            and die "pigz $dir/$file failed\n";
         unlink "$dir/$file" or die "unlink $dir/$file: $!\n";
         s/^\Q$file\E/$file.gz/;
      }
   }

   open $fh, ">", "$dir/MANIFEST" or die "$dir/MANIFEST: $!\n";
   print $fh @manifest or die "$dir/MANIFEST: $!\n";
   close $fh or die "$dir/MANIFEST: $!\n";
}

if (@ARGV && $ARGV[0] eq "--stage") {
   stage_binary $ARGV[1];
   exit;
}

if (@ARGV && $ARGV[0] eq "--dist-prebuilt") {
   dist_prebuilt $ARGV[1];
   exit;
}

my $file = "prebuilt/" . filename (platform);
my %build_requires = (
   "Digest::SHA"            => 0,
   "IO::Uncompress::Gunzip" => 0,
);

unless (-f $file || -f "$file.gz") {
   %build_requires = (
      %build_requires,
      "HTTP::Tiny"      => 0,
      "IO::Socket::SSL" => 0,
      "Net::SSLeay"     => 0,
   );
}

WriteMakefile (
   NAME           => "Alien::Tclsh",
   VERSION_FROM   => "Tclsh.pm",
   ABSTRACT_FROM  => "Tclsh.pm",
   AUTHOR         => "Marc Lehmann",
   LICENSE        => "perl_5",
   PM             => { "Tclsh.pm" => '$(INST_LIBDIR)/Tclsh.pm' },
   BUILD_REQUIRES => \%build_requires,
   TEST_REQUIRES  => { "Test::More" => 0 },
   dist           => {
      COMPRESS => "pigz -11",
      SUFFIX   => ".gz",
      DIST_CP  => "cp",
   },
);

sub MY::postamble {
   my $source = -f $file ? $file : -f "$file.gz" ? "$file.gz" : "";

   <<"MAKE";
pure_all :: \$(INST_SCRIPT)/$exe

\$(INST_SCRIPT)/$exe : \$(FIRST_MAKEFILE) binaries.pl $source
	\$(PERLRUN) Makefile.PL --stage "\$(INST_SCRIPT)"

MAKE
}

package MY;

sub distdir {
   my $self = shift;
   my $make = $self->SUPER::distdir (@_);

   $make =~ s{(\ndistdir\s*:)}{\t\$(PERLRUN) Makefile.PL --dist-prebuilt "\$(DISTVNAME)"\n$1}
      or die "Cannot locate MakeMaker distdir target\n";

   $make
}
