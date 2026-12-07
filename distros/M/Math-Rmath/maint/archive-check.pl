use v5.36;
use version ();

# Only self-contained regular files/directories may enter the release check.
# In particular, names inside the root do not make symlink targets safe.
sub validate_rmath_archive ($archive,$root) {
    my $has_runner = 0;
    for my $member ($archive->get_files) {
        my $path = $member->full_path;
        die "Unsafe distribution member: $path"
            unless ($path eq $root || $path =~ m{\A\Q$root\E/}) &&
                $path !~ /[\\:\0]/ &&
                $path !~ m{(?:\A|/)\.\.?(?:/|\z)} &&
                ($member->is_file || $member->is_dir) &&
                !$member->is_symlink && !$member->is_hardlink &&
                !length($member->linkname // '');
        $has_runner = 1 if $path eq "$root/maint/ci.pl" && $member->is_file;
    }
    die 'Distribution archive has no regular maint/ci.pl' unless $has_runner;
    return 1;
}

# Compare effective installation requirements semantically, not lexically:
# CPAN metadata writers may spell the same Perl version differently.
sub validate_rmath_metadata ($release,$configured) {
    for my $field (qw(name version)) {
        die "Archive metadata differs from configured $field\n"
            unless defined($release->{$field}) &&
                $release->{$field} eq $configured->{$field};
    }
    for my $field (qw(author license)) {
        die "Archive metadata differs from configured $field\n"
            unless join("\0",@{$release->{$field} // []}) eq
                join("\0",@{$configured->{$field} // []});
    }
    for my $phase (qw(configure build runtime test)) {
        my $actual = $release->{prereqs}{$phase}{requires} // {};
        my $expected = $configured->{prereqs}{$phase}{requires} // {};
        for my $module (keys %$expected) {
            die "Archive metadata missing $phase prerequisite $module\n"
                unless exists($actual->{$module});
            die "Archive metadata has different $phase prerequisite $module\n"
                unless version->parse($actual->{$module}) ==
                    version->parse($expected->{$module});
        }
        for my $module (keys %$actual) {
            die "Archive metadata has unexpected $phase prerequisite $module\n"
                unless exists($expected->{$module});
        }
    }
    for my $directory (@{$configured->{no_index}{directory} // []}) {
        die "Archive metadata lost no_index directory $directory\n"
            unless grep {$_ eq $directory} @{$release->{no_index}{directory} // []};
    }
    return 1;
}
1;
