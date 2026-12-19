#!/usr/bin/perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Temp qw(tempfile);
use JSON::PP;
use URI;
use FindBin ();
use lib "$FindBin::RealBin/../../../../lib";
use PETSGI::Target::X16 ();

my ($feed_path, $approval_path, $output, $audit_path) = @ARGV;
die "usage: $0 FEED.json REVIEWED.json OUTPUT_DIRECTORY [AUDIT.json]\n"
    unless (@ARGV == 3 || @ARGV == 4) && -d $output;

sub read_bytes {
    my ($path, $limit) = @_;
    open my $file, '<:raw', $path or die "open $path: $!\n";
    die "file exceeds size limit: $path\n" if -s $file > $limit;
    my $bytes = do { local $/; <$file> } // '';
    close $file or die "close $path: $!\n";
    return $bytes;
}

sub publish {
    my ($path, $bytes) = @_;
    my ($file, $temp) = tempfile(DIR => $output, UNLINK => 1);
    binmode $file, ':raw' or die "binmode: $!\n";
    print {$file} $bytes or die "write $temp: $!\n";
    close $file or die "close $temp: $!\n";
    chmod 0644, $temp or die "chmod $temp: $!\n";
    rename $temp, "$output/$path" or die "publish $path: $!\n";
}

sub extract_prg {
    my ($package, $review) = @_;
    my $bytes = read_bytes($review->{file}, 32 * 1024 * 1024);
    return $bytes if $package->{format} eq 'prg';
    die "unsupported format\n" unless $package->{format} eq 'zip';
    require Archive::Zip;
    my $archive = Archive::Zip->new;
    # Archive::Zip requires a seekable file handle with an OS file descriptor.
    my ($temp, $path) = tempfile(UNLINK => 1);
    binmode $temp, ':raw' or die "binmode: $!\n";
    print {$temp} $bytes or die "write archive: $!\n";
    close $temp or die "close archive: $!\n";
    die "invalid ZIP\n" unless $archive->read($path) == Archive::Zip::AZ_OK();
    my @members = grep { !$_->isDirectory && $_->fileName =~ /\.prg\z/i } $archive->members;
    my $member_name = $package->{prg} // $review->{member};
    @members = grep { $_->fileName eq $member_name } @members if defined $member_name;
    die "expected one matching PRG in ZIP\n" unless @members == 1;
    die "ZIP member exceeds launch limit\n" if $members[0]->uncompressedSize
        > PETSGI::Target::X16::prg_limit($review->{launch} // 'basic', 4);
    return scalar $members[0]->contents;
}

my $json = JSON::PP->new->utf8->canonical->pretty;
my $feed = $json->decode(read_bytes($feed_path, 4 * 1024 * 1024));
my $reviews = $json->decode(read_bytes($approval_path, 1024 * 1024));
my $audit = defined $audit_path ? $json->decode(read_bytes($audit_path, 1024 * 1024)) : {};
die "unsupported feed schema\n"
    unless $feed->{schema_version} == 1 && ref $feed->{programs} eq 'ARRAY';
my %seen;
my @index;
for my $entry (@{$feed->{programs}}) {
    my $id = $entry->{appid};
    die "invalid or duplicate appid\n" unless defined $id && !ref($id) && $id =~ /\S/ && !$seen{$id}++;
    die "invalid package array for $id\n"
        if defined $entry->{packages} && ref $entry->{packages} ne 'ARRAY';
    my @packages = defined $entry->{packages} ? @{$entry->{packages}} :
        ($entry->{package} ? $entry->{package} : ());
    my @items;
    for my $i (0 .. $#packages) {
        my $package = $packages[$i];
        next unless ref $package eq 'HASH' && ($package->{format} // '') =~ /\A(?:prg|zip)\z/;
        my $url = $package->{url} // '';
        next unless $url =~ m{\Ahttps?://}i && $url !~ /[\s\x00-\x1f\x7f]/;
        my $uri = URI->new($url);
        next unless length($uri->host // '') && !defined $uri->userinfo;
        my $number = 1 + $i;
        my $review = $reviews->{$id}{$number};
        # A reordered or replaced feed record must never pick up another package's review.
        $review = {} unless $review && ($review->{url} // '') eq $url;
        my $record = {
            format => $package->{format},
            url => $url,
            label => $review->{label} // uc($package->{format}) . " $number",
            status => $review->{status} // $audit->{$url} // 'Launch not yet verified',
        };
        $record->{prg} = $package->{prg} if defined $package->{prg};
        if (defined $review->{sha256}) {
            my $bytes = extract_prg($package, $review);
            my $digest = sha256_hex($bytes);
            die "PRG digest mismatch: $id/$number\n" unless $digest eq $review->{sha256};
            my $launch = $review->{launch} // 'basic';
            PETSGI::Target::X16::validate_prg($bytes, $launch, 4);
            $record->{size} = length($bytes);
            $record->{minimum_loader} = length($bytes) > 4096 ? 4 : 3;
            publish("$digest.prg", $bytes);
            @$record{qw(sha256 launch status)} = ($digest, $launch, 'Runnable');
        }
        push @items, $record;
    }
    my %title = map { $_ => $entry->{$_} } qw(appid name category version description page_url source_url);
    $title{category} ||= 'Other';
    $title{name} = $id unless ($title{name} // '') =~ /\S/;
    $title{author} = $entry->{author}{name} // 'Unknown';
    $title{packages} = \@items;
    push @index, \%title;
}
publish('index.json', $json->encode(\@index));
