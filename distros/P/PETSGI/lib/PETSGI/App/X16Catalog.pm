package PETSGI::App::X16Catalog;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json);
use PETSGI;
use PETSGI::Page qw(page text go back item cursor_menu text_template);
use PETSGI::Target::X16 ();

sub pages {
my (%args) = @_;
my $root = $args{root};
open my $file, '<:raw', "$root/index.json" or die "open catalog index: $!\n";
my $index = do { local $/; <$file> };
my $titles = decode_json($index);
close $file or die "close catalog index: $!\n";

my $display = sub {
    my ($value, $limit) = @_;
    $value //= '';
    $value =~ s/\s+/ /g;
    $value =~ s/[^\x20-\x7e]/?/g;
    return length($value) > $limit ? substr($value, 0, $limit - 3) . '...' : $value;
};

my $title_details = sub {
    my ($title) = @_;
    my %lines = (
        name => $display->($title->{name}, 39),
        author => $display->($title->{author}, 33),
        version => $display->($title->{version}, 30),
    );
    my $description = $title->{description} // '';
    while ($description =~ /(\S+)/g) {
        my $word = $display->($1, 39);
        my $rows = $lines{description} //= [''];
        if (length($rows->[-1]) + length($word) + 1 > 39 && length($rows->[-1])) {
            last if @$rows == 4;
            push @$rows, '';
        }
        $rows->[-1] .= ' ' if length($rows->[-1]);
        $rows->[-1] .= $word;
    }
    $lines{description} //= [];
    if ($args{template}) {
        text_template($args{template}, %lines);
    } else {
        text $lines{name};
        text "BY $lines{author}";
        text "VERSION $lines{version}";
        text $_ for @{$lines{description}};
    }
};

my $snapshot = 'x' . substr(sha256_hex($index), 0, 12);
my $page_size = 15;
my @titles = sort { lc($a->{name}) cmp lc($b->{name}) || $a->{appid} cmp $b->{appid} }
    grep { grep { ($_->{format} // '') eq 'prg' } @{$_->{packages}} } @$titles;
my %categories;
push @{$categories{$_->{category}}}, $_ for @titles;
my @categories = sort { lc($a) cmp lc($b) || $a cmp $b } keys %categories;

my %pages = (minimum_loader => 3,
    hello => sub { page { text 'X16 FILES NEEDS X16 LOADER 3'; } },
);

my $paginated_menu = sub {
    my ($pages, $prefix, $heading, $rows, $back) = @_;
    my @remaining = @$rows;
    my $number = 0;
    do {
        my $current = ++$number;
        my @window = splice @remaining, 0, $page_size;
        my $id = "$prefix-$current";
        my %scroll;
        $scroll{previous} = "$prefix-" . ($current - 1) . "-$page_size" if $current > 1;
        $scroll{next} = "$prefix-" . ($current + 1) if @remaining;
        for my $row (1 .. (@window || 1)) {
            $pages->{"$id-$row"} = sub {
                page {
                    text $display->($heading, 39);
                    text "PAGE $current";
                    text 'NO TITLES IN THIS VIEW' unless @window;
                    cursor_menu({%scroll, selected => $row}, @window, $back);
                };
            };
        }
        $pages->{$id} = $pages->{"$id-1"};
    } while (@remaining);
};

my $title_list = sub {
    my ($prefix, $heading, $entries, $back) = @_;
    my @rows;
    for my $title (@$entries) {
        my $page_number = 1 + int(@rows / $page_size);
        my $row = 1 + @rows % $page_size;
        my $detail = "$prefix-$page_number-$row-t";
        my $return = "$prefix-$page_number-$row";
        my @packages = grep { ($_->{format} // '') eq 'prg' } @{$title->{packages}};
        my @package_rows;
        for my $package (@packages) {
            my $select = "$detail-p" . (1 + @package_rows);
            my $label = $package->{sha256} ? "Run $package->{label}" : $package->{label} . " - status";
            push @package_rows, item(label => $display->($label, 37), to => go(page => $select));
            $pages{$select} = sub {
                my $status = $package->{status};
                if ($package->{sha256}) {
                    my $launch = $package->{launch} // 'basic';
                    my $bytes = eval { PETSGI::Target::X16::prg_file(
                        "$root/$package->{sha256}.prg", launch => $launch, loader => 4) };
                    if ($bytes && sha256_hex($$bytes) eq $package->{sha256}) {
                        my $loader = ($ENV{HTTP_X_PETSGI_LOADER} // '') eq '4' ? 4 : 3;
                        if (length($$bytes) <= PETSGI::Target::X16::prg_limit($launch, $loader)) {
                            return $launch eq 'basic-stub' ? {basic_stub => $bytes} : $bytes;
                        }
                        $status = 'REQUIRES X16 LOADER 4';
                    } else {
                        $status = 'VERIFIED PRG IS UNAVAILABLE';
                    }
                }
                return page {
                    text $display->($title->{name}, 39);
                    text $display->($status, 39);
                    cursor_menu({}, item(label => 'B/LEFT  Back to title', to => back(page => $detail)));
                };
            };
        }
        my $to_list = item(label => 'B/LEFT  Back to titles', to => back(page => $return));
        if (@package_rows > 12) {
            my $packages_page = "$detail-m";
            $paginated_menu->(\%pages, $packages_page, $title->{name}, \@package_rows,
                item(label => 'B/LEFT  Back to title', to => back(page => $detail)));
            @package_rows = (item(label => 'Choose a PRG', to => go(page => "$packages_page-1")));
        }
        push @rows, item(label => $display->($title->{name}, 37), to => go(page => $detail));
        $pages{$detail} = sub {
            page {
                $title_details->($title);
                cursor_menu({}, @package_rows, $to_list);
            };
        };
        if ($prefix eq "$snapshot-all" && $args{featured} && $args{featured}{$title->{appid}}) {
            $pages{$args{featured}{$title->{appid}}} = $pages{$detail};
        }
    }
    $paginated_menu->(\%pages, $prefix, $heading, \@rows, $back);
};

my $all = "$snapshot-all";
my $by_category = "$snapshot-cat";
$title_list->($all, 'ALL DIRECT PRGS', \@titles,
    item(label => 'B/LEFT  Main menu', to => back(page => "$snapshot-menu-1")));
my @category_rows;
for my $category (@categories) {
    my $page_number = 1 + int(@category_rows / $page_size);
    my $row = 1 + @category_rows % $page_size;
    my $prefix = "$snapshot-c" . (1 + @category_rows);
    my $entries = $categories{$category};
    push @category_rows, item(label => $display->("$category (" . @$entries . ')', 37), to => go(page => "$prefix-1"));
    $title_list->($prefix, $category, $entries,
        item(label => 'B/LEFT  Categories', to => back(page => "$by_category-$page_number-$row")));
}
$paginated_menu->(\%pages, $by_category, 'BY CATEGORY', \@category_rows,
    item(label => 'B/LEFT  Main menu', to => back(page => "$snapshot-menu-2")));

for my $row (1, 2) {
    $pages{"$snapshot-menu-$row"} = sub {
        page {
            text 'X16 FILES';
            text scalar(@titles) . ' DIRECT PRGS';
            cursor_menu({selected => $row},
                item(label => 'All direct PRGs', to => go(page => "$all-1")),
                item(label => 'By category', to => go(page => "$by_category-1")),
                ($args{home} ? item(label => 'B/LEFT  Christmas home', to => back(page => $args{home})) : item(label => 'Quit', key => 'Q')));
        };
    };
}
$pages{menu} = $pages{"$snapshot-menu-1"};
# Loader 3 writes a single literal page token. After a feed refresh, recover
# to the menu instead of interpreting old row numbers in the new snapshot.
if (($ENV{QUERY_STRING} // '') =~ /\Apage=(x[0-9a-f]{12}-[a-z0-9-]{1,18})\z/ && !exists $pages{$1}) {
    $pages{$1} = sub {
        page {
            text 'CATALOG UPDATED';
            cursor_menu({}, item(label => 'Open current catalog', to => go(page => "$snapshot-menu-1")));
        };
    };
}
return %pages;
}

1;
