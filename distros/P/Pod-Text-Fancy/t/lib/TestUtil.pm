package TestUtil;
use v5.14;
use warnings;
use Encode ();
use Text::VisualWidth::PP ();
use Exporter 'import';
our @EXPORT = qw(render vwidth plain warnings_of);

# Render POD file $file with formatter $class and options, returning
# decoded output as a character string.
sub render {
    my ($class, $opt, $file) = @_;
    my $parser = $class->new(%$opt);
    my $out = '';
    $parser->output_string(\$out);
    $parser->parse_file($file);
    return Encode::is_utf8($out) ? $out : Encode::decode('UTF-8', $out);
}

sub plain { my $s = shift; $s =~ s/\e\[[\d;:]*[mK]//g; $s }

sub vwidth { Text::VisualWidth::PP::width(plain(shift)) }

sub warnings_of {
    my $code = shift;
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    $code->();
    return @w;
}

1;
