use v5.36;

package Programs;

# Copied as it is from Ekorn-Pipeline-Workers' xt/lib/Programs.pm, on
# 2026-11-29, with its xt/examples.t; a change to either that suits
# Workers' copies goes to them. This distribution's docs save no files,
# so only the running is used here.
#
# Running the docs' programs, for xt/howto.t and xt/examples.t: finding
# the files a doc saves beside its programs, and running a program in a
# folder of its own.
#
# A worker loads its function from a module, never the program
# (Ekorn-Pipeline's 2026-0065, D7), so a doc has files beside its
# programs. A code block after a line <!-- file: lib/My/Module.pm --> is
# such a file, not run (2026-0065's D10).
#
# A program runs from a list, with STDOUT and STDERR sent to files,
# rather than through a shell, so that it runs alike on Linux, macOS and
# Windows, where CI runs it.

use Cwd      qw(getcwd);
use Exporter qw(import);

our @EXPORT_OK = qw(sections_and_files run_in write_file read_file);

my $home = getcwd;


# Read a Markdown file: for each line, the number of the heading it's
# under, of any level to ###; and each file's path, by the line its code
# starts at.
sub sections_and_files ($file) {
    open my $in, '<:encoding(UTF-8)', $file or die "Can't read $file: $!";
    my @lines = <$in>;
    close $in;
    my(@section_of, %file_at, $path, $fenced);
    my $heading = 0;
    for my $n (1 .. @lines) {
        my $line = $lines[$n - 1];
        $section_of[$n] = $heading;
        if ($line =~ m( \A ``` )x) {
            $fenced = !$fenced;
            $file_at{$n + 1} = $path if $fenced && defined $path;
            undef $path;
            next;
        }
        next       if $fenced || $line !~ m( \S )x;
        $heading++ if $line            =~ m( \A \#{1,3} \  )x;
        # A marker counts for the next code block, if nothing comes
        # between them.
        ($path) = $line =~ m( \A <!--\ file:\ (\S+)\ --> )x;
    }
    return \@section_of, \%file_at;
}


# Run a command in a folder, giving its exit status, what it printed and
# what it wrote to STDERR.
sub run_in ($dir, @command) {
    open my $stdout, '>&', \*STDOUT or die "Can't keep STDOUT: $!";
    open my $stderr, '>&', \*STDERR or die "Can't keep STDERR: $!";
    chdir $dir or die "Can't change to $dir: $!";
    open STDOUT, '>', 'stdout' or die "Can't write $dir/stdout: $!";
    open STDERR, '>', 'stderr' or die "Can't write $dir/stderr: $!";
    my $status = system { $command[0] } @command;
    open STDOUT, '>&', $stdout or die "Can't restore STDOUT: $!";
    open STDERR, '>&', $stderr or die "Can't restore STDERR: $!";
    my @output = map { read_file("$dir/$_") } qw(stdout stderr);
    chdir $home or die "Can't change back to $home: $!";
    return $status, @output;
}


sub write_file ($path, $text) {
    open my $out, '>:encoding(UTF-8)', $path or die "Can't write $path: $!";
    print { $out } $text;
    close $out or die "Can't write $path: $!";
    return;
}


sub read_file ($path) {
    open my $in, '<:encoding(UTF-8)', $path or die "Can't read $path: $!";
    my $text = do { local $/ = undef; <$in> };
    close $in;
    return $text;
}

1;
