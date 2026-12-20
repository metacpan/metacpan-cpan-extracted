=head1 Madagascar program generator

Run /usr/bin/perl sfdoc2pm_pt1.pl after selecting a program and category
in sfnameNcategory.txt beside the script. Example: sfget data.
Preview the parameters with sf_doc_read.pl sfget.

Part 1 registers the category in misc/L_SU_global_constants.pm and writes
the Perl module, configuration and specification under sunix, configs and
specs. Review the configuration before running Part 2.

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
$developer_sunix_categories[16] = 'unix';
$developer_sunix_categories[17] = '';

=head2 CHANGES and their DATES

B<V1.2.3 December 18, 2026>

Expand the six sfwindow parameter families for axes 1 through 9 before
validating Perl names. The original Madagascar text file is unchanged.

B<V1.2.2 December 18, 2026>

Write Madagascar documentation as navigable POD sections and parameter
headings in the generated module. Part 2 preserves these headings.

B<V1.2.1 Dec 17 2026>

Part 1 now writes C<$max_index> into each Madagascar C<*_spec.pm> file
as it generates the file. Perl arrays start at zero, so C<$#names> gives
the last parameter index, one less than the number of parameters.

Part 1 passes that index to C<write_spec()> in C<sunix_package.pm>.
The C<get_header_section()> method in C<sunix_spec.pm> writes the
declaration into the header. For example, C<sfget> has two parameters,
C<all> at index 0 and C<parform> at index 1. Its header contains

    my $max_index = 1;

If you add or remove parameters in the configuration file, Part 2
recalculates the index and updates both the module and the specification.
Existing SU callers that omit the index still receive the placeholder.

V1.2.0 Dec 17 2026 Read the selected Madagascar text file through sfdoc.pm.
Use SF_DOC_DIR to override /usr/local/madagascar/share/doc/madagascar/txt.
Preserve empty defaults and validate parameters before updating the registry.

V1.1.1 Jan 2 2026 Improved comments
V1.1.2 Dec 17 2026 Automatically add the selected program to the
       developer category hash in misc/L_SU_global_constants.pm.
       Alphabetize only the selected category when adding an entry.
       Avoid duplicates and conflicting categories. Save a backup.
       Locate the constants file relative to this script and restart
       once after an update so that the modified constants can be loaded.

=cut

use Moose;
our $VERSION = '1.2.3';

use FindBin qw($RealBin);
use Cwd qw(abs_path);
BEGIN { $ENV{SeismicUnixGui} = abs_path("$RealBin/../../..") }
use lib "$RealBin/../../../../..";
use File::Spec;
use File::Copy qw(copy);
use File::Temp qw(tempfile);
use File::Basename qw(dirname);

use aliased 'App::SeismicUnixGui::developer::code::sunix::sfdoc';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sunix_package';
use aliased 'App::SeismicUnixGui::developer::code::sunix::sfdoc2pm_nameNcategory';

my ($program, $index, $category) = sfdoc2pm_nameNcategory->new->selection;
my $doc = sfdoc->new;
my $lines = $doc->read_document($program);
my $params = $doc->parameters($lines);
my @names = @{$params->{_names}};
die "No parameters found in $program.txt\n" unless @names;
my %seen;
for my $name (@names) {
    die "Cannot generate a Perl method for '$name' in $program.txt\n"
        unless $name =~ /\A[A-Za-z_]\w*\z/;
    die "Duplicate parameter '$name' in $program.txt\n" if $seen{$name}++;
}
my $root = $ENV{SeismicUnixGui};
my ($modules, $configs, $specs) = map { File::Spec->catdir($root, $_, $category) }
    qw(sunix configs specs);
for my $dir ($modules, $configs, $specs) {
    die "Missing or unwritable directory $dir\n" unless -d $dir && -w $dir;
}
my $constants = File::Spec->catfile($root, 'misc', 'L_SU_global_constants.pm');
if (update_global_constants($constants, $program, $index)) {
    exec $^X, $0, @ARGV or die "Cannot restart $0: $!";
}

print "$program ($category): ", scalar(@names), " parameters\n";
my $writer = sunix_package->new;
$writer->set_file_out(["$program.pm"]);
$writer->set_config_file_out(["$program.config"]);
$writer->set_spec_file_out([$program . '_spec.pm']);
$writer->set_path_out4configs([$configs]);
$writer->set_path_out4specs([$specs]);
$writer->set_path_out4sunix([$modules]);
$writer->set_package_name([$program]);
$writer->set_param_names($params->{_names});
$writer->set_param_values($params->{_values});
# The shared writer accepts the complete documentation as an array of lines.
$writer->set_sfdoc_aref($lines);
$writer->write_pm($doc->pod_header($program, $lines));
$writer->write_config();
$writer->write_spec($#names);

=head2 sub update_global_constants

Add the selected program to the developer category hash.
Return 1 if the file was changed, or 0 if the entry already exists.

=cut

sub update_global_constants {

    my ($file, $program, $category) = @_;

    die "Invalid program name\n"
        unless defined $program && $program =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    die "Invalid category number\n"
        unless defined $category && $category =~ /\A(?:0|[1-9][0-9]*)\z/;

    open my $in, '<', $file or die "Cannot read $file: $!\n";
    my @lines = <$in>;
    close $in or die "Cannot close $file: $!\n";

    # Use the category definitions in the actual constants file.
    my $valid_category = 0;
    my ($hash_start, $hash_end);

    for (my $i = 0; $i < scalar @lines; $i++) {
        if ($lines[$i] =~ /^\s*\$developer_sunix_categories\[$category\]\s*=\s*'[^']+'\s*;/) {
            $valid_category = 1;
        }
        if ($lines[$i] =~ /^\s*my \$developer_sunix_category_h\s*=\s*\{\s*$/) {
            die "More than one developer category hash in $file\n"
                if defined $hash_start;
            $hash_start = $i;
        }
        if (defined $hash_start && !defined $hash_end &&
            $lines[$i] =~ /^\s*\};\s*$/) {
            $hash_end = $i;
        }
    }

    die "Category $category has no directory defined in $file\n"
        unless $valid_category;
    die "Cannot locate the developer category hash in $file\n"
        unless defined $hash_start && defined $hash_end;

    # Locate all entries belonging to the requested category.
    my @category_indices;
    my @category_names;
    my %category_lines;
    my $entry_exists = 0;
    my $indent = "\t\t";
    my $width = 0;

    for (my $i = $hash_start + 1; $i < $hash_end; $i++) {
        next if $lines[$i] =~ /^\s*(?:#.*)?$/;

        # Read the name, category number and original spacing.
        die "Unexpected entry in category hash at line " . ($i + 1) . "\n"
            unless $lines[$i] =~ /^(\h*)_([A-Za-z0-9_]+)(\h*)=>\h*\$developer_sunix_categories\[([0-9]+)\]\h*,\h*(?:#.*)?\r?\n?$/;
        my ($spacing, $name, $padding, $number) = ($1, $2, $3, $4);

        if ($name eq $program) {
            die "$program already belongs to category $number, not $category\n"
                if $number != $category;
            die "Duplicate entry for $program in $file\n" if $entry_exists;
            $entry_exists = 1;
        }

        if ($number == $category) {
            die "Duplicate entry for $name in $file\n"
                if exists $category_lines{$name};
            push @category_indices, $i;
            push @category_names, $name;
            $category_lines{$name} = $lines[$i];
            $indent = $spacing;
            my $entry_width = length($name) + 1 + length($padding);
            $width = $entry_width if $entry_width > $width;
        }
    }

    if ($entry_exists) {
        print "sfdoc2pm_pt1.pl, $program already belongs to category $category\n";
        return 0;
    }

    # Keep the existing alignment and use alphabetical (case-insensitive) order.
    $width = length($program) + 2 if $width < length($program) + 2;
    my $newline = $lines[$hash_start] =~ /\r\n$/ ? "\r\n" : "\n";
    my $new_line = sprintf('%s%-*s=> $developer_sunix_categories[%d],',
        $indent, $width, '_' . $program, $category) . $newline;

    $category_lines{$program} = $new_line;
    push @category_names, $program;
    @category_names = sort { lc($a) cmp lc($b) || $a cmp $b } @category_names;

    if (@category_indices) {
        # The supplied constants file has contiguous blocks for each category.
        # Stop rather than move comments or unrelated entries unexpectedly.
        for (my $i = 1; $i < scalar @category_indices; $i++) {
            die "Category $category is not a contiguous group in $file\n"
                if $category_indices[$i] != $category_indices[$i - 1] + 1;
        }

        my @sorted_lines;
        foreach my $name (@category_names) {
            push @sorted_lines, $category_lines{$name};
        }
        splice @lines, $category_indices[0], scalar(@category_indices), @sorted_lines;
    }
    else {
        # A valid category may have no entries yet (e.g., picks).
        my $insert_at = $hash_end;
        while ($insert_at > $hash_start + 1 && $lines[$insert_at - 1] =~ /^\s*$/) {
            $insert_at--;
        }
        splice @lines, $insert_at, 0, $newline, $new_line;
    }

    # Write to a temporary file first, preserving the original permissions.
    my ($out, $temp_file) = tempfile('L_SU_global_constants_XXXXXX',
        DIR => dirname($file), UNLINK => 1);
    my $mode = (stat($file))[2];
    die "Cannot stat $file: $!\n" unless defined $mode;
    chmod($mode & 07777, $temp_file) or die "Cannot set permissions: $!\n";
    print {$out} @lines or die "Cannot write $temp_file: $!\n";
    close $out or die "Cannot close $temp_file: $!\n";

    my $backup_file = $file . '.bak';
    copy($file, $backup_file) or die "Cannot create $backup_file: $!\n";
    rename($temp_file, $file) or die "Cannot replace $file: $!\n";

    print "sfdoc2pm_pt1.pl, added $program to category $category in alphabetical order\n";
    print "sfdoc2pm_pt1.pl, backup: $backup_file\n";
    return 1;
}

1;