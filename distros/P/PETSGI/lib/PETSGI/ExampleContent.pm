package PETSGI::ExampleContent;
use strict;
use warnings;
# Normal distribution: read the explicitly selected source asset. The
# curated single-file builds replace this module with the same static content.
sub load {
    my ($path, $key)=@_;
    open my $fh,'<:raw',$path or die "open $path: $!";
    my $bytes=do {local $/; <$fh>};
    close $fh or die "close $path: $!";
    return $bytes;
}
1;
