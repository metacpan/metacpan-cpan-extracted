#!/usr/bin/perl
use strict;
use warnings;
use Archive::Zip qw(:ERROR_CODES);
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use File::Temp qw(tempfile);
use FindBin ();
use lib "$FindBin::RealBin/../../../../lib";
use PETSGI::App::X16Package ();
use PETSGI::Target::X16 ();

my ($zip,$root,$label,$folder,$entry,$source) = @ARGV;
die "usage: $0 ZIP PRIVATE_DIRECTORY LABEL FOLDER ENTRY SOURCE_URL\n"
    unless @ARGV==6 && -d $root && $folder =~ /\A[A-Z0-9-]{1,12}\z/
      && $entry =~ /\A[A-Z0-9_.-]{1,30}\z/ && $label =~ /\A[\x20-\x7e]{1,60}\z/
      && $source =~ m{\Ahttps://[^\s]+\z};
my $archive=Archive::Zip->new;
die "could not read archive\n" unless $archive->read($zip)==AZ_OK;
my @files;
my %names;
sub publish {
    my ($name,$bytes)=@_;
    my ($out,$temp)=tempfile(DIR=>$root,UNLINK=>1);
    binmode $out,':raw';
    print {$out} $bytes or die "write $temp: $!\n";
    close $out or die "close $temp: $!\n";
    chmod 0644,$temp or die "chmod $temp: $!\n";
    rename $temp,"$root/$name" or die "publish $name: $!\n";
}
for my $member ($archive->members) {
    next if $member->isDirectory;
    my $original=$member->fileName;
    # Only metadata filenames may be normalized to uppercase.
    $original=uc($original) if $original =~ /\.txt\z/i;
    # Flat runtime files and accompanying credits. Build specifications,
    # platform launchers and other archive files are omitted.
    next unless $original =~ /\A[A-Z0-9][A-Z0-9_.-]{0,29}\z/
        && ($original =~ /\.(?:BIN|PRG|ZSM|MEC|PHY|RUL|XMS|TXT)\z/
            || $original eq 'LICENSE' || $original eq 'ENGINE-THIRD-PARTY-LICENSE');
    die "duplicate or reserved name\n" if $names{$original}++ || $original =~ /\APETSGI-/;
    my $size=$member->uncompressedSize;
    die "asset exceeds limit\n" unless $size>0 && $size<=524288;
    my $bytes=$member->contents;
    die "ZIP member size mismatch\n" unless length($bytes)==$size;
    PETSGI::Target::X16::validate_prg($bytes,'basic-stub',4) if $original eq $entry;
    my $sha=sha256_hex($bytes);
    publish($sha,$bytes);
    push @files,{name=>$original,size=>$size,sha256=>$sha};
}
die "entry absent or too many files\n" unless $names{$entry} && @files<=64;
my $m={label=>$label,folder=>$folder,entry=>$entry,source=>$source,
       files=>[sort {$a->{name} cmp $b->{name}} @files]};
publish('manifest.json',JSON::PP->new->canonical->pretty->encode($m));
PETSGI::App::X16Package::manifest($root);
my $total=0; $total+=$_->{size} for @files;
printf "%s: %d files, %d bytes\n",$label,scalar(@files),$total;
