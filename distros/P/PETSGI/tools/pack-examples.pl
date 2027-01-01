#!/usr/bin/env perl
use 5.016;
use strict;
use warnings;
use Cwd qw(abs_path getcwd);
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);
use Module::Metadata;
use JSON::PP qw(decode_json);
use Fcntl qw(O_CREAT O_EXCL O_WRONLY);

# Explicit example manifest, not a generic dependency scanner or application
# packager. Only these shipped source files and reviewed modules are accepted.
my ($output,$only);
GetOptions('output=s'=>\$output,'only=s'=>\$only)
    or die "Usage: $0 --output /path/to/directory [--only example-id]\n";
die "Usage: $0 --output /path/to/directory [--only example-id]\n"
    unless defined $output && !@ARGV;
$output=File::Spec->rel2abs($output);
my $root=abs_path("$Bin/..");
sub slurp {
    open my $fh,'<:raw',$_[0] or die "read $_[0]: $!\n";
    my $bytes=do {local $/; <$fh>}; close $fh or die $!;
    return $bytes;
}
my @examples=@{decode_json(slurp("$root/web/standalone-examples.json"))};
@examples=grep {$_->{id} eq $only} @examples if defined $only;
die "unknown example id\n" unless @examples;
make_path($output);
for my $e (@examples) {
    die "output already exists: $output/$e->{id}.cgi\n" if -e "$output/$e->{id}.cgi";
}
my @project=qw(PETSGI.pm PETSGI/Adapter/X16CGI.pm PETSGI/BASIC/CursorMenu.pm
    PETSGI/BASIC/Program.pm PETSGI/BrowserInfo.pm PETSGI/Page.pm PETSGI/Reader.pm
    PETSGI/Reader/Syntax.pm PETSGI/Target/X16.pm PETSGI/Target/X16/CursorMenu.pm
    PETSGI/Target/X16/Reader.pm PETSGI/Target/X16/Theme.pm PETSGI/Target/X16/Music.pm
    PETSGI/Adapter/CGITiny.pm PETSGI/App/IECLab.pm PETSGI/App/PETPilot.pm
    PETSGI/App/Files.pm PETSGI/App/PETdiskFiles.pm PETSGI/Application.pm
    PETSGI/HTTPRange.pm PETSGI/Binding/Meatloaf.pm PETSGI/Binding/PETdiskMax.pm PETSGI/Context.pm
    PETSGI/Directory/Entry.pm PETSGI/Materializer/File.pm PETSGI/Request.pm
    PETSGI/Resource.pm PETSGI/Response.pm PETSGI/Target/C64.pm PETSGI/Target/IEC.pm
    PETSGI/Target/PET40.pm PETSGI/Target/PET40/Christmas.pm);
my %external=(
    'CGI/Tiny.pm'=>'1.003', 'CGI/Tiny/_Debug.pm'=>undef, 'CGI/Tiny/Multipart.pm'=>undef,
    'Dispatch/Fu.pm'=>'1.07', 'Util/H2O.pm'=>'0.24', 'Util/H2O/More.pm'=>'0.4.6',
);

sub stage_file {
    my ($stage,$from,$name)=@_;
    my $to="$stage/fatlib/$name";
    make_path(dirname($to));
    copy($from,$to) or die "copy $from: $!\n";
}
my %external_path;
for my $name (sort keys %external) {
    my ($from)=grep {-f $_} map { "$_/$name" } grep {!ref} @INC;
    die "missing dependency $name; install reviewed build dependencies\n" unless $from;
    if (defined $external{$name}) {
        my $version=Module::Metadata->new_from_file($from)->version;
        die "$name version $version differs from reviewed $external{$name}\n"
            unless defined($version) && "$version" eq $external{$name};
    }
    $external_path{$name}=abs_path($from);
}
my $fat=Module::Metadata->new_from_module('App::FatPacker');
die "Install App::FatPacker 0.010008 in the build environment\n"
    unless $fat && $fat->version == 0.010008;
my $notices=slurp("$root/docs/STARTER-LICENSES.md");
$notices =~ s/^/# /mg;
for my $e (@examples) {
    my $stage=tempdir(CLEANUP=>1);
    stage_file($stage,"$root/lib/$_",$_) for @project;
    stage_file($stage,$external_path{$_},$_) for sort keys %external;
    if ($e->{assets}) {
        # Embed only the known, shipped static texts. Never read arbitrary
        # template paths or copy host data. Hex encoding preserves exact bytes.
        my $asset="$stage/fatlib/PETSGI/ExampleContent.pm";
        open my $fh,'>:raw',$asset or die $!;
        print {$fh} "package PETSGI::ExampleContent;\nuse strict; use warnings;\nmy %content=(\n";
        for my $key (sort keys %{$e->{assets}}) {
            die "invalid asset key" unless $key =~ /\A[a-z0-9-]+\z/;
            my $data=unpack('H*',slurp("$root/$e->{assets}{$key}"));
            print {$fh} "'$key'=>pack('H*','$data'),\n";
        }
        print {$fh} ");\nsub load { my (\$path,\$key)=\@_; die 'unknown embedded content' unless exists \$content{\$key}; return \$content{\$key}; }\n1;\n";
        close $fh or die $!;
    }
    my $source=slurp("$root/$e->{source}");
    # Remove checkout-relative module path, retaining FindBin for harmless
    # asset path arguments. Mark standalone HTML links without trusting Host.
    $source =~ s/^use lib [^\n]*;\n//mg;
    $source =~ s/^use strict;/BEGIN { no warnings 'once'; \$PETSGI::BrowserInfo::standalone=1; }\nuse strict;/m;
    $source =~ s/^#![^\n]*/#!\/usr\/bin\/env perl/;
    my $driver="$stage/driver.cgi";
    open my $fh,'>:raw',$driver or die $!;
    print {$fh} $source; close $fh or die $!;
    my $cwd=getcwd();
    chdir $stage or die "chdir $stage: $!";
    open my $in,'-|',$^X,'-MApp::FatPacker=-run_script','-e','1','--','file',$driver
        or die "run fatpack: $!";
    binmode $in; my $packed=do {local $/; <$in>};
    close $in or die "fatpack failed for $e->{id}\n";
    chdir $cwd or die $!;
    die "fatpack output invalid\n" unless $packed =~ /\A#!.*\n/ && $packed =~ /END OF FATPACK CODE/;
    $packed =~ s/\A(#![^\n]*\n)/$1# Generated by tools\/pack-examples.pl from $e->{source}.\n$notices\n/;
    my $dest="$output/$e->{id}.cgi";
    sysopen my $out,$dest,O_CREAT|O_EXCL|O_WRONLY,0755 or die "create $dest: $!";
    binmode $out; print {$out} $packed or die $!; close $out or die $!;
    print "$dest (",length($packed)," bytes)\n";
}
