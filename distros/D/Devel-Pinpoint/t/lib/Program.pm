package Program;

=pod

Runs programs with Devel::Pinpoint, and reads what they print.

=cut

use v5.38;
use Exporter 'import';
use File::Temp ();

our @EXPORT = qw(write_file warnings_of marks_of);

my $directory = File::Temp->newdir;

sub write_file ($name, $content) {
    open my $out, '>:raw', "$directory/$name" or die $!;
    print $out $content;
    close $out or die $!;
    return "$directory/$name";
}

# What a program prints. The directory is left out.
sub warnings_of ($program, @options) {
    my $path = write_file('program.pl', $program);
    my $pid  = open(my $out, '-|') // die $!;
    if (!$pid) {
        open STDERR, '>&', \*STDOUT or die $!;
        exec $^X, (map { "-I$_" } @INC, $directory), (@options ? @options : '-MDevel::Pinpoint'), $path or die $!;
    }
    my $printed = join '', <$out>;
    close $out or $printed .= "It has failed: $?\n";
    return $printed =~ s/\Q$directory\E\///gr;
}

# Runs the lines as a single program, and returns what is marked in each of them, with its note
sub marks_of ($setup, @lines) {
    my $printed = warnings_of(join "\n", "use v5.38; $setup", @lines);
    die $printed if $printed =~ /^It has failed/m;
    my @marks = map { [] } @lines;
    my ($line, $source);
    for (split /\n/, $printed) {
        ($line, $source) = ($1, $2) if /\A\s*(\d+) \| (.*)/;
        next if !/\A\s+\| (\s*)(\^+) (.+)/;
        my ($text, $note) = (substr($source, length $1, length $2), $3);
        push $marks[ $line - 2 ]->@*, $note =~ /\A(?:contains|has|needs) / ? "$text $note" : "$text is $note";
    }
    return map { join ', ', @$_ } @marks;
}

1;
