# Remove build-host library search paths from the embedded Linux Tk.
# Run with the unmodified native Tclkit, using a distinct input pathname.
lassign $argv input output scratch

set v [vlerq open $input]
set dirs [vlerq get $v 0 dirs]
set i [lsearch -exact [vlerq get $dirs * name] lib]
if {$i < 0 || [vlerq get $dirs $i parent] != 0} {
   error "missing root lib directory"
}
set files [vlerq get $dirs $i files]
set j [lsearch -exact [vlerq get $files * name] libtcl9tk9.0.so]
if {$j < 0} {
   error "missing embedded Tk library"
}

set data [vlerq get $files $j contents]
set size [vlerq get $files $j size]
if {[string length $data] != $size} {
   set data [vfs::zip -mode decompress $data]
}
if {[string length $data] != $size || [string range $data 0 3] ne "\x7fELF"} {
   error "invalid embedded Tk library"
}

set fd [open $scratch wb]
puts -nonewline $fd $data
close $fd

set tags [exec readelf -d $scratch]
if {![regexp {\((RPATH|RUNPATH)\)} $tags]} {
   file copy -force $input $output
   exit
}
puts [exec chrpath -l $scratch]
exec chrpath -d $scratch
if {[regexp {\((RPATH|RUNPATH)\)} [exec readelf -d $scratch]]} {
   error "failed to remove Tk library search path"
}
set fd [open $scratch rb]
set data [read $fd]
close $fd
if {[string length $data] != $size} {
   error "chrpath changed library size"
}

set packed [vfs::zip -mode compress $data]
if {[string length $packed] >= $size} {
   set packed $data
}
set files [vlerq set $files $j contents $packed]
set dirs [vlerq set $dirs $i files $files]
set v [vlerq set $v 0 dirs $dirs]

# The final Metakit trailer gives the archive size minus 16 bytes.
# Preserve the complete executable prefix, including any alignment padding.
set fd [open $input rb]
seek $fd -16 end
binary scan [read $fd 16] I4 trailer
set len [expr {[lindex $trailer 1] + 16}]
set off [expr {[file size $input] - $len}]
if {$off <= 0} {
   error "invalid Metakit trailer"
}
seek $fd $off start
if {[read $fd 4] ne "JL\x1a\x00"} {
   error "invalid Metakit header"
}
binary scan [read $fd 4] I headerlen
if {$headerlen != $len} {
   error "inconsistent Metakit archive size"
}
seek $fd 0 start
set out [open $output wb]
if {[fcopy $fd $out -size $off] != $off} {
   error "incomplete executable prefix"
}
set archive [vlerq emit $v]
puts -nonewline $out $archive
close $out
close $fd

if {[vlerq emit [vlerq open $output]] ne $archive} {
   error "Metakit round-trip verification failed"
}
