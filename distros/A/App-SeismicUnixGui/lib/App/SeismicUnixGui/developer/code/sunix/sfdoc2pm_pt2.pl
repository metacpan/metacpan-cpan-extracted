
=head1 DOCUMENTATION

=head2 SYNOPSIS

PROGRAM NAME:  sfdoc2pm_pt2.pl							

 AUTHOR: Juan Lorenzo
 DATE:   December 17, 2026
 DESCRIPTION: update 
 			  spec-file to include correct
 			  bindings of the screen parameters 
 			  
 Version: 0.0.4
 Registers missing colon and slash paths in misc/L_SU_path.pm before updating bindings.

=head2 USE

=head4 Examples

=head3 NOTES

Select the same program in sfnameNcategory.txt as in Part 1.
Optional bindings are read from developer/Stripped/<category>/<program>_changes.txt.
Use zero-based parameter indices. For sfsegyread, bind bfile, hfile and tfile with

    0 bin
    3 txt
    12 rsf

 	Program group array and the directory names:
 		
$developer_sunix_categories[0]  = 'data';
$developer_sunix_categories[1]  = 'datum';
$developer_sunix_categories[2]  = 'plot';
$developer_sunix_categories[3]  = 'filter';
$developer_sunix_categories[4]  = 'header';
$developer_sunix_categories[5]  = 'inversion';
$developer_sunix_categories[6]  = 'migration';
$developer_sunix_categories[7]  = 'model';
$developer_sunix_categories[8]  = 'NMO_Vel_Stk';
$developer_sunix_categories[9]  = 'par';
$developer_sunix_categories[10] = 'picks';
$developer_sunix_categories[11] = 'shapeNcut';
$developer_sunix_categories[12] = 'shell';
$developer_sunix_categories[13] = 'statsMath';
$developer_sunix_categories[14] = 'transform';
$developer_sunix_categories[15] = 'well';
$developer_sunix_categories[16] = '';
  	

=head2 CHANGES and their DATES

B<Version 0.0.4, December 18, 2026>

Read the optional changes file once using its absolute project path.
Validate zero-based parameter indices and support RSF directory bindings.
Replace the generated sections on subsequent runs without duplicating them.

B<Version 0.0.3, December 17, 2026>

Skip optional binding edits when the changes file is absent. Set the
maximum index from the configuration in both generated files, including
on repeated runs. Repair missing semicolons and avoid duplicate GUI entries.

B<Version 0.0.2, December 17, 2026>

Before updating the GUI bindings, the script reads the program and
category from C<sfnameNcategory.txt> and uses C<get_category_index()>
to obtain the category number. For example, C<sukdmig3d migration>
selects category 6.

The script adds missing entries to both specification path tables in
C<misc/L_SU_path.pm>. The Perl package path uses C<::> and the file
system path uses C</>. Registration runs even when the program has
no optional changes file.

Matching entries remain unchanged. A duplicate or conflicting entry
stops the update before the script writes either table. When a change
is needed, the script saves a backup beside C<L_SU_path.pm> and
prints its location after the update.

Automatically modify *_spec to include bindings to directories by
in including a file within the correct category directory
e.g., :
~/Stripped/migration/sumigps_changes.txt

Bindings are used to link a right-click to a directory
where the output files are stored.


=cut

use Moose;
use FindBin qw($RealBin);
use Cwd qw(abs_path);
use lib "$RealBin/../../../../..";
BEGIN { $ENV{SeismicUnixGui} = abs_path("$RealBin/../../..") }
use File::Spec;
use File::Temp qw(tempfile);
use File::Copy qw(copy);
use File::Basename qw(dirname);
our $VERSION = '0.0.4';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sfdoc2pm_nameNcategory';


my ($program, $index, $category) = sfdoc2pm_nameNcategory->new->selection;
my $root = $ENV{SeismicUnixGui};
my $config = "$root/configs/$category/$program.config";
my $spec = "$root/specs/$category/$program" . '_spec.pm';
my $module = "$root/sunix/$category/$program.pm";
my $constants = "$root/misc/L_SU_global_constants.pm";
my $changes = "$root/developer/Stripped/$category/$program" . '_changes.txt';

my @rows = grep { !/^\s*(?:#|$)/ } split /\n/, read_text($config);
die "No parameters in $config\n" unless @rows;
my $max = $#rows;
my %plans;
for my $file ($module, $spec) {
    my $source = read_text($file);
    my $count = ($source =~ s/^(\h*my\h+\$max_index\h*=\h*)(?:# Insert a number here|\d+\h*;?)(\h*(?:#.*)?)$/$1$max;$2/gm);
    die "Expected one max_index declaration in $file\n" unless $count == 1;
    $plans{$file} = $source;
}

# Part 1 registers the category hash. Part 2 also registers the GUI list.
my $text = read_text($constants);
my $array = 'sunix_' . $category . '_programs';
if ($text =~ /^my\s+\@\Q$array\E\s*=\s*\((.*?)\);/ms) {
    my ($items, $pos) = ($1, $-[1]);
    unless ($items =~ /['"]\Q$program\E['"]/) {
        substr($text, $pos, 0) = qq{\n\t"$program",};
    }
    $plans{$constants} = $text;
} else {
    die "Cannot find $array in $constants\n";
}
if (-e $changes) {
    die "Cannot read $changes\n" unless -f $changes && -r _;
    $plans{$spec} = apply_bindings($plans{$spec}, $changes, $max);
} else {
    print "No optional $changes. Keeping existing bindings.\n";
}
register_spec_paths("$root/misc/L_SU_path.pm", $program, $index);
for my $file ($module, $spec, $constants) {
    save_changed($file, $plans{$file});
}
print "$program ($category): ", scalar(@rows), " parameters, max_index = $max\n";

# SF changes files use the same zero-based indices as the config array.
sub apply_bindings {
    my ($source, $path, $max) = @_;
    my %types = (
        bin => 'BIN', txt => 'TXT', text => 'TXT', rsf => 'RSF',
        dat => 'DAT', segd => 'SEGD', segy => 'SEGY', sgy => 'SEGY',
        su => 'SU', pl => 'PL',
    );
    my (%seen, %code);
    my $slot = 0;
    for my $row (split /\n/, read_text($path)) {
        $row =~ s/#.*//;
        next unless $row =~ /\S/;
        my ($i, $type) = $row =~ /^\s*(0|[1-9]\d*)\s+(\w+)\s*$/;
        die "Invalid binding '$row' in $path (indices 0..$max)\n"
            unless defined $i && $i <= $max && exists $types{$type};
        die "Duplicate binding for index $i in $path\n" if $seen{$i}++;
        my $dir = $type eq 'pl' ? 'PL_SEISMIC' : 'DATA_SEISMIC_' . $types{$type};
        my $ext = $type eq 'pl' ? '' : '$suffix_' . lc($types{$type});
        $code{binding_index} .= "\t\$index[$slot] = $i;\n";
        $code{file_dialog_type} .= "\t\$type[\$index[$slot]] = \$file_dialog_type->{_Data};\n";
        $code{prefix} .= "\t\$prefix[ \$index[$slot] ] = '\$$dir' . \".'/'.\";\n";
        $code{suffix} .= "\t\$suffix[ \$index[$slot] ] = '$ext';\n";
        ++$slot;
    }
    die "No bindings in $path. Leaving the specification unchanged.\n" unless $slot;
    for my $key (qw(binding_index file_dialog_type prefix suffix)) {
        my $field = "_$key" . '_aref';
        my $block = "\t# BEGIN SF $key\n$code{$key}\t# END SF $key\n";
        # Replace only our generated lines. Preserve the surrounding template.
        $source =~ s/^\t# BEGIN SF $key\n.*?^\t# END SF $key\n//ms;
        my $count = ($source =~ s/^(\h*\$\w+_spec\h*->\{\Q$field\E\}\h*=\h*\\\@\w+;)/$block$1/gm);
        die "Expected one assignment for $field in the specification\n" unless $count == 1;
    }
    print "Applied $slot bindings from $path\n";
    return $source;
}

sub read_text {
    my ($path) = @_;
    open my $in, '<', $path or die "Cannot open $path: $!";
    local $/;
    return scalar <$in>;
}

sub save_changed {
    my ($path, $new) = @_;
    return if read_text($path) eq $new;
    my ($out, $tmp) = tempfile('sfdoc_XXXXXX', DIR => dirname($path), UNLINK => 1);
    print {$out} $new or die "Cannot write $tmp: $!";
    close $out or die "Cannot close $tmp: $!";
    chmod((stat $path)[2] & 0777, $tmp) or die "Cannot chmod $tmp: $!";
    copy($path, "$tmp.bak") or die "Cannot back up $path: $!";
    rename($tmp, $path) or die "Cannot replace $path: $!";
    print "Updated $path (backup $tmp.bak)\n";
}

sub register_spec_paths {
    my ($file, $program, $category) = @_;
    die "Invalid program or category\n" unless defined $program && defined $category
        && $program =~ /\A[A-Za-z_]\w*\z/ && $category =~ /\A[0-9]+\z/;

    open my $in, '<', $file or die "Cannot read $file: $!";
    my @lines = <$in>;
    close $in or die "Cannot close $file: $!";
    die "Unknown category $category in $file\n"
        unless grep { /^\s*\$developer_sunix_categories\[$category\]\s*=\s*'[^']+'/ } @lines;

    my $changed = 0;
    for my $kind (qw(colon slash)) {
        my $sep = $kind eq 'colon' ? '::' : '/';
        my $rhs = '$global_libs_w_' . $kind . "->{_specs} . '$sep'";
        my $suffix = '. $developer_sunix_categories[' . $category . '],';
        my @starts = grep { $lines[$_] =~ /^\s*my \$specifications_path_w_$kind\s*=\s*\{\s*$/ } 0..$#lines;
        die "Expected one $kind path table\n" unless @starts == 1;
        my $start = $starts[0] + 1;
        my ($end) = grep { $lines[$_] =~ /^\s*\};\s*$/ } $start..$#lines;
        die "Unterminated $kind table\n" unless defined $end;
        my @keys = grep { $lines[$_] =~ /^\s*['"]?_\Q$program\E['"]?\s*=>/ } $start..$end-1;
        if (@keys) {
            my $i = $keys[0];
            die "Duplicate or conflicting $kind path for $program in $file\n"
                unless @keys == 1 && $lines[$i] =~ /=>\s*\Q$rhs\E\s*$/
                    && $lines[$i+1] =~ /^\s*\Q$suffix\E\s*$/;
            next;
        }

        # Insert after the last program in this category.
        my $at = $end;
        for my $i ($start..$end-1) {
            $at = $i + 1 if $lines[$i] =~ /^\s*\Q$suffix\E\s*$/;
        }
        splice @lines, $at, 0, "\t_$program => $rhs\n", "\t  $suffix\n";
        $changed++;
    }
    return unless $changed;

    my ($out, $tmp) = tempfile('L_SU_path_XXXXXX', DIR => dirname($file), UNLINK => 1);
    print {$out} @lines or die "Cannot write $tmp: $!";
    close $out or die "Cannot close $tmp: $!";
    my $mode = (stat $file)[2] // die "Cannot stat $file: $!";
    chmod($mode & 0777, $tmp) or die "Cannot chmod $tmp: $!";
    my $backup = "$tmp.bak";
    copy($file, $backup) or die "Cannot back up $file: $!";
    rename($tmp, $file) or die "Cannot replace $file: $!";
    print "Added $changed path(s) for $program in $file. Backup saved at $backup\n";
}
