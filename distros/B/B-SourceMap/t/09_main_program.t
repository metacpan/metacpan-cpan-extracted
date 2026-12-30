=pod

The main program is no sub and no file that is required, so perl completes it in another way.

=cut

use v5.38;
use Test2::V0;
use File::Temp ();

my $directory = File::Temp->newdir;

sub write_file ($name, $content) {
    open my $out, '>', "$directory/$name" or die $!;
    print $out $content;
    close $out or die $!;
    return "$directory/$name";
}

write_file 'Recorder.pm', <<'END';
package Recorder;
use v5.38;
use B::SourceMap;
sub import ($, @others) { B::SourceMap->start($0, @others) }

# Stopped as late as possible: the ops of the main program still are there
END {
    say join ' ', map { $_->{unknown} ? "$_->{op}:$_->{unknown}" : "$_->{text}:$_->{line}:$_->{column}" } B::SourceMap->stop->@*;
}
1;
END

# What a program prints that uses this module
sub output_of ($program, @options) {
    my $path = write_file 'program.pl', $program;
    open my $out, '-|', $^X, (map { "-I$_" } @INC, $directory), @options, $path or die $!;
    my $output = join '', <$out>;
    ok close $out, 'the program ends well';
    return $output =~ s/\n\z//r;
}

is output_of('my ($x, $y) = (1, 2); my $z = $x + $y;', '-MRecorder'), '+:1:33', 'a single line';
is output_of(<<'END', '-MRecorder'), '-:6:11 if:2:9 <:2:15 *:4:7 .:8:9 .:8:3', 'the subs come first';
my ($x, $y) = (1, 2);
print '' if $x < 1;
{
    $x * $y;
}
sub f { $x - $y }
package Other;
$x . '-' . $y;
END
is output_of(<<'END'), 'if:3:9 >:3:15', 'from the statement after the one that starts';
my $x = 1;
BEGIN { require Recorder; Recorder->import }
print '' if $x > 2;
END
is output_of("use v5.38;\nBEGIN { my \$x = 1; \$x + 1 }\nif (0) { \$0 . 1 }\nmy \$y = \$0 x 2;\n__END__\n\$x + 1", '-MRecorder'), '+:2:22 x:4:11',
   'what is gone before the end is left out';
is output_of('my $x = 1; $x += 1; BEGIN { require Recorder; Recorder->import } $x *= 2;'), '*=:1:68', 'nothing from before the start';

write_file 'other.pl', "\n\n\$x *= 2;\n";
is output_of(<<"END"), '+=:3:3 *=:3:3 -=:7:3', 'each operator with its own file';
BEGIN { require Recorder; Recorder->import('$directory/other.pl') }
my \$x = 1;
\$x += 1;
#line 3 "$directory/other.pl"
\$x *= 2;
#line 7 "$directory/program.pl"
\$x -= 2;
END
write_file 'Generated.pm', "package Generated;\nmy \$x = 1;\nsub f { \$x - 1 }\n\$x += 1;\n#line 1 \"template\"\n\$x *= 2;\n1;\n";
is output_of("BEGIN { require Recorder; Recorder->import('Generated.pm') } use Generated;"), '-:3:11 +=:4:3', 'a file that ends as another one';
is output_of('sub f { $_[0] + 1 }', '-MRecorder'), '+:1:14', 'a program without statements';
is output_of('', '-MRecorder'), '', 'an empty program';

done_testing;
