package PXDE::Launcher::View;
use v5.36;
use File::Basename qw(dirname);
use File::Spec;
use Encode qw(decode FB_CROAK);

sub document_path ($class) {
    return File::Spec->rel2abs(dirname(__FILE__) . '/assets/launcher.rml');
}
sub escape ($text) {
    $text //= '';
    $text =~ s/&/&amp;/g;
    $text =~ s/</&lt;/g;
    $text =~ s/>/&gt;/g;
    $text =~ s/"/&quot;/g;
    $text =~ s/'/&#39;/g;
    $text =~ s/\{/&#123;/g;
    $text =~ s/\}/&#125;/g;
    return $text;
}
sub icon_markup ($class, $path = undef) {
    if (defined $path) {
        # The DOM expects Unicode, while Linux filenames may contain raw bytes.
        $path = eval { decode('UTF-8', $path, FB_CROAK) } unless utf8::is_utf8($path);
        if (defined $path && $path =~ m{\A/}) {
            my $tag = $path =~ /\.svg\z/i ? 'svg' : 'img';
            # RmlUi 6.3 treats one leading slash as its asset-root marker.
            # Add that marker before the actual absolute Linux filename.
            return '<' . $tag . ' class="icon" src="' . escape('/' . $path) . '"/>';
        }
    }
    return '<span class="icon fallback"></span>';
}
sub category_markup ($class, $categories, $active) {
    return join '', map {
        my $item = $categories->[$_];
        '<button id="category-' . $_ . '" class="category' .
            ($item->{id} eq $active ? ' selected' : '') . '">' .
            escape($item->{label}) . '</button>';
    } 0 .. $#$categories;
}
sub app_markup ($class, $launcher, $entries, $paths = undef) {
    return '<div class="empty">No matching applications.</div>' unless @$entries;
    $paths //= $launcher->can('icon_paths') ? $launcher->icon_paths($entries)
        : [map { scalar $launcher->icon_path($_) } @$entries];
    return join '', map {
        my $entry = $entries->[$_];
        '<button id="app-' . $_ . '" class="app' . ($_ == 0 ? ' selected' : '') .
            '" title="' . escape($entry->comment // $entry->name) . '">' .
            $class->icon_markup($paths->[$_]) .
            '<span class="name">' . escape($entry->name) . '</span></button>';
    } 0 .. $#$entries;
}
1;
