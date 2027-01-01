package PETSGI::HTTPRange;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Exporter 'import';
our @EXPORT_OK=qw(byte_range);

# Only call for complete, successful binary GET/HEAD entities.
# End is inclusive. HEAD describes the full representation.
sub byte_range {
    my ($method,$range,$if_range,$body,$headers)=@_;
    my $size=length($body);
    $headers->{'Accept-Ranges'}='bytes';
    $headers->{ETag}='"'.sha256_hex($body).'"';
    my $status=200;
    if ($method eq 'GET' && length($range//'') &&
        (!length($if_range//'') || $if_range eq $headers->{ETag})) {
        my ($lo,$hi);
        if ($range =~ /\Abytes=([0-9]{1,12})-([0-9]{0,12})\z/i) {
            ($lo,$hi)=(0+$1,length($2)?0+$2:$size-1);
            $hi=$size-1 if $hi >= $size;
        } elsif ($range =~ /\Abytes=-([0-9]{1,12})\z/i && $1>0) {
            ($lo,$hi)=($1 >= $size?0:$size-$1,$size-1);
        }
        if (!defined($lo) || $lo >= $size || $hi<$lo) {
            $headers->{'Content-Range'}="bytes */$size";
            ($status,$body)=(416,'');
        } else {
            $headers->{'Content-Range'}="bytes $lo-$hi/$size";
            ($status,$body)=(206,substr($body,$lo,$hi-$lo+1));
        }
    }
    $headers->{'Content-Length'}=length($body);
    return ($status,$body);
}
1;
