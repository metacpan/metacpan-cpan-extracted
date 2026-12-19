package PETSGI::Page;

use strict;
use warnings;
use Exporter 'import';

our @EXPORT_OK = qw(page text theme heading rule status menu go back item cursor_menu text_file text_template);
our $current_page;

sub page (&) {
    my ($build) = @_;
    my $description = { lines => [] };
    local $current_page = $description;
    $build->();
    return $description;
}

sub text {
    my ($value) = @_;
    die "text must be called inside page\n" unless $current_page;
    die "expected printable ASCII text\n"
        unless defined $value && $value =~ /\A[\x20-\x7e]{0,70}\z/;
    push @{$current_page->{lines}}, $value;
}

# Presentation hints are optional; monochrome targets consume the same text.
sub theme {
    my ($name) = @_;
    die "theme must be called inside page\n" unless $current_page;
    die "unknown theme\n" unless defined $name && $name =~ /\A(?:classic|christmas)\z/;
    $current_page->{theme} = $name;
}

sub _styled_text {
    my ($role, $value) = @_;
    text($value);
    $current_page->{line_roles}{@{$current_page->{lines}}-1} = $role;
}

sub heading { _styled_text('heading', $_[0]); }
sub rule { _styled_text('rule', '-' x 36); }
sub status { _styled_text('status', $_[0]); }

sub go {
    my (%destination) = @_;
    my $name = $destination{page};
    die "invalid destination page\n"
        unless defined $name && $name =~ /\A[a-z0-9_-]{1,31}\z/;
    return $name;
}

sub back {
    return { back => go(@_) };
}

sub menu {
    my (@items) = @_;
    die "menu must be called once inside page\n"
        unless $current_page && !$current_page->{menu} && !$current_page->{cursor_menu};
    die "menu requires key and item pairs\n" if !@items || @items % 2;
    my @choices;
    my %used;
    while (@items) {
        my ($key, $item) = splice @items, 0, 2;
        die "invalid or repeated menu key\n"
            unless $key =~ /\A[A-Z0-9]\z/ && !$used{$key}++;
        die "invalid menu item\n" unless ref $item eq 'ARRAY' && @$item >= 1 && @$item <= 2;
        my ($label, $destination) = @$item;
        my $is_back = ref $destination eq 'HASH' && exists $destination->{back};
        die "back requires the B menu key\n" if $is_back && $key ne 'B';
        $destination = $destination->{back} if $is_back;
        text(($is_back ? 'B/LEFT' : $key) . "  $label");
        push @choices, [$key, defined $destination ? go(page => $destination) : undef, $is_back];
    }
    $current_page->{menu} = \@choices;
}

sub item {
    my (%args) = @_;
    my ($label, $destination, $key) = @args{qw(label to key)};
    die "expected printable menu label\n"
        unless defined $label && $label =~ /\A[\x20-\x7e]{1,37}\z/;
    die "invalid shortcut\n" if defined $key && $key !~ /\A[A-Z0-9]\z/;
    my $back = ref $destination eq 'HASH' && exists $destination->{back};
    $destination = $destination->{back} if $back;
    return { label => $label, to => defined $destination ? go(page => $destination) : undef,
             key => $key, back => $back };
}

sub cursor_menu {
    my ($options, @items) = @_;
    die "cursor_menu must be called once inside page\n"
        unless $current_page && !$current_page->{menu} && !$current_page->{cursor_menu};
    die "cursor_menu expects options and up to 17 items\n"
        unless ref $options eq 'HASH' && @items <= 17;
    my $selected = $options->{selected} // 1;
    die "invalid selected row\n" unless $selected =~ /\A[1-9][0-9]*\z/
        && $selected <= (@items || 1);
    my %keys;
    my $back = 0;
    for my $item (@items) {
        die "expected an item\n" unless ref $item eq 'HASH' && exists $item->{label};
        my $key = $item->{key};
        die "duplicate shortcut\n" if defined $key && $keys{$key}++;
        die "duplicate Back item\n" if $item->{back} && $back++;
    }
    die "B is reserved for Back\n" if $back && $keys{B};
    $current_page->{cursor_menu} = {
        selected => $selected, items => \@items,
        map { defined $options->{$_} ? ($_ => go(page => $options->{$_})) : () } qw(previous next),
    };
}

sub text_template {
    my ($path, %values) = @_;
    require Template;
    my $engine = Template->new({ ABSOLUTE => 1, RELATIVE => 1 });
    my $output = '';
    $engine->process($path, \%values, \$output) or die $engine->error . "\n";
    text($_) for split /\r?\n/, $output;
}

# A text file emits into the same page as inline text(). Paths and values
# come from application code. Values are interpolated once, without eval.
sub text_file {
    my ($path, %values) = @_;
    open my $file, '<:raw', $path or die "open $path: $!\n";
    while (my $line = <$file>) {
        $line =~ s/\r?\n\z//;
        $line =~ s/\{\{([a-zA-Z_][a-zA-Z_0-9]*)\}\}/
            defined $values{$1} ? $values{$1} : die "missing template value: $1\n"
        /gex;
        text($line);
    }
    close $file or die "close $path: $!\n";
}

1;
