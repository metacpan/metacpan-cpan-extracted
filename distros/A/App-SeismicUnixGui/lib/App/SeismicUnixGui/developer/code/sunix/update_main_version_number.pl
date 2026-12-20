use Moose;

=head2 SYNOPSIS

PERL PROGRAM NAME: update_main_version_number.pl

AUTHOR:  

DATE: V 0.1 May 3 2023

DESCRIPTION: replace version number in key files

Version: 0.2


=head2 USE

=head3 NOTES



=head4 Examples

=head2 SYNOPSIS
    
=head2 CHANGES and their DATES

Sep 25 2023
Also change name of the InstallationGuide

July 31, 2026
Updated paths

December 19, 2026 (0.2)

Resolve paths from the script directory regardless of the launch directory.
Back up each changed file once, including both PDF references in one edit.
Report unmatched text and leave unchanged files alone.

=cut

use FindBin qw($RealBin);
use File::Copy qw(copy);
use File::Path qw(make_path);

my (@file, @path2file, @line2find, @replacement);
my $up3dirs = '/../../..';
my $up4dirs = '/../../../..';

=head2 set replacement text
and file

=cut

my $local       = $RealBin;
my $old_version = '0.87.7';
my $new_version = '0.88.0';

my $i = 0;
$line2find[$i]   = ("L_SUV$old_version.pl");
# print("line2find   = $line2find[$i]\n");
$replacement[$i] = ("L_SUV$new_version.pl");
print("replacement = $replacement[$i]\n");
$file[$i]        = 'L_SU.pl';
print("  in file: $file[$i]\n");
$path2file[$i]   = $local . $up3dirs . '/script';

$i = 1;
$line2find[$i] = "VERSION = '$old_version';";
# print("line2find   = $line2find[$i]\n");
$replacement[$i] = "VERSION = '$new_version';";
print("replacement = $replacement[$i]\n");
$file[$i]      = 'About.pm';
print("  in file: $file[$i]\n");
$path2file[$i] = $local . $up3dirs . '/messages';

$i = 2;
$line2find[$i] =
  "_program_title                 => 'SeismicUnixGui V$old_version',";
# print("line2find   = $line2find[$i]\n");
$replacement[$i] =
  "_program_title                 => 'SeismicUnixGui V$new_version',";
print("replacement = $replacement[$i]\n");
$file[$i]      = 'L_SU_global_constants.pm';
print("  in file: $file[$i]\n");
$path2file[$i] = $local . $up3dirs . '/misc';

$i = 3;
$line2find[$i] = "VERSION = '$old_version';";
# print("line2find   = $line2find[$i]\n");
$replacement[$i] = "VERSION = '$new_version';";
print("replacement = $replacement[$i]\n");
$file[$i]      = 'SeismicUnixGui.pm';
print("  in file: $file[$i]\n");
$path2file[$i] = $local . $up4dirs;

$i = 4;
$line2find[$i]     = "'SeismicUnixGuiInstallationGuide$old_version.pdf';";
# print("line2find   = $line2find[$i]\n");
$replacement[$i] = "'SeismicUnixGuiInstallationGuide$new_version.pdf';";
print("replacement = $replacement[$i]\n");
$file[$i]         = 'help_button_messages.pm';
print("  in file: $file[$i]\n");
$path2file[$i]    = $local . $up3dirs . '/messages';

$i = 5;
$line2find[$i]     = "'SeismicUnixGuiTutorial$old_version.pdf';";
# print("line2find   = $line2find[$i]\n");
$replacement[$i] = "'SeismicUnixGuiTutorial$new_version.pdf';";
print("replacement = $replacement[$i]\n");
$file[$i]         = 'help_button_messages.pm';
print("  in file: $file[$i]\n");
$path2file[$i]    = $local . $up3dirs . '/messages';

=head2 Set files and paths

=cut

my (%contents, %original, %archive);
for my $i (0 .. $#file) {
    my $path = "$path2file[$i]/$file[$i]";
    unless (exists $contents{$path}) {
        open my $in, '<:raw', $path or die "Cannot read $path: $!";
        local $/;
        $original{$path} = $contents{$path} = <$in> // '';
        close $in or die "Cannot close $path: $!";
        $archive{$path} = "$path2file[$i]/archive";
    }
    my $old = $line2find[$i];
    if (index($contents{$path}, $old) < 0) {
        print "Skipping $file[$i] (no match for $old)\n";
        next;
    }
    $contents{$path} =~ s/\Q$old\E/$replacement[$i]/g;
}

my @changed = grep { $original{$_} ne $contents{$_} } sort keys %contents;
for my $path (@changed) {
    make_path($archive{$path});
    my ($name) = $path =~ m{([^/]+)$};
    my $backup = "$archive{$path}/${name}_bck";
    copy($path, $backup) or die "Cannot back up $path to $backup: $!";
}
for my $path (@changed) {
    open my $out, '>:raw', $path or die "Cannot write $path: $!";
    print {$out} $contents{$path} or die "Cannot write $path: $!";
    close $out or die "Cannot close $path: $!";
    print "Updated $path\n";
}

print("Do not forget to update the internal name of the SeismicUnixGuiInstallationGuide \n
       and SeismicUnixTutorial too.\n
	   As well, update other contents of the file as necessary\n");
