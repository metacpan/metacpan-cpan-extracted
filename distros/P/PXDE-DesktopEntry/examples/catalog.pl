use v5.36;
use PXDE::DesktopEntry::Catalog;
binmode STDOUT, ':encoding(UTF-8)';
my $catalog = PXDE::DesktopEntry::Catalog->new;
my @entries = @ARGV ? $catalog->search(join ' ', @ARGV) : $catalog->applications;
say $_->id . "\t" . $_->name for @entries;
