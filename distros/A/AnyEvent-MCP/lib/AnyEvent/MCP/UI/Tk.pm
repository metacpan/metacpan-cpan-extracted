package AnyEvent::MCP::UI::Tk;

use common::sense;
use File::Temp ();
use AnyEvent::Util ();
use AnyEvent::MCP ();
use AnyEvent::MCP::UI::Tcl ();

my $renderer = do { local $/; <DATA> };

sub new {
   my ($class, %arg) = @_;
   bless \%arg, $class
}

# Tcl lists constructed by Tcl itself; arbitrary strings never become source.
sub literal {
   my ($v) = @_;
   return "[list " . join (" ", map literal ($_), @$v) . "]" if ref $v eq "ARRAY";
   return "[list " . join (" ", map { literal ($_) . " " . literal ($v->{$_}) } sort keys %$v) . "]"
      if ref $v eq "HASH";

   "[encoding convertfrom utf-8 [binary decode hex {" . unpack ("H*", AnyEvent::MCP::utf8enc ($v)) . "}]]"
}

sub dialog {
   my ($self, %arg) = @_;

   my ($fh, $file) = File::Temp::tempfile ("mcp-tk-XXXXXXXX", SUFFIX => ".tcl", TMPDIR => 1, UNLINK => 1);
   binmode $fh, ":raw";
   print {$fh} $renderer, "\nif {[catch {main ", literal (\%arg),
      "} message]} {puts stderr \$message; exit 2}\n" or die "Write Tk script: $!";
   close $fh or die "Close Tk script: $!";

   for my $exe ($self->{exe} ? $self->{exe} : AnyEvent::MCP::UI::Tcl::candidates ()) {
      next unless $self->{exe} || defined scalar AnyEvent::MCP::UI::Tcl::version ($exe);

      my ($output, $error, $pid);
      local $SIG{TERM} = local $SIG{INT} = "DEFAULT";
      my @signals = map { AE::signal $_, sub {
         kill TERM => $pid if $pid;
         exit 1;
      } } qw(TERM INT);
      my $status = AnyEvent::Util::run_cmd ([$exe, $file, "-name", "anyevent-mcp"],
         "<" => \"", ">" => \$output, "2>" => \$error, '$$' => \$pid, close_all => 1,
      )->recv;

      # Only a positively identified startup failure allows a fallback.
      next if $status == 75 << 8 && !length $output && !$self->{exe};
      !$status && $output =~ s/\AREADY\r?\n//
         or die "Tk dialog failed ($status): $error\n";
      $self->{exe} = $exe;

      return (undef, {}) if $output =~ /\ACANCEL\r?\n\z/;
      $output =~ s/\ARESULT ([0-9a-f]+)\r?\n//
         or die "Invalid Tk dialog result\n";
      my $action = AnyEvent::MCP::utf8dec (pack "H*", $1);
      my %values;
      while ($output =~ s/\AVALUE ([0-9a-f]+) ([0-9a-f]*)\r?\n//) {
         $values{AnyEvent::MCP::utf8dec (pack "H*", $1)} = AnyEvent::MCP::utf8dec (pack "H*", $2);
      }
      length $output and die "Invalid Tk field result\n";

      return ($action, \%values)
   }

   $self->{unavailable} = 1;
   die "No usable Tcl/Tk runtime or graphical display\n"
}

1

__DATA__
# syntax begin tcl

# Private renderer. Application data reaches this code as Tcl lists, not eval.

proc get {d key {default {}}} {
   if {[dict exists $d $key]} {return [dict get $d $key]}
   return $default
}

proc hex {s} {
   binary encode hex [encoding convertto utf-8 $s]
}

proc default_action {w action {nonblank {}}} {
   global fields vars
   if {[winfo class $w] eq "Text"} return
   if {$nonblank ne {}} {
      lassign [dict get $fields $nonblank] kind id
      if {![regexp {\S} $vars($id)]} return
   }
   finish $action
}

# A dialog-wide default takes precedence over a focused widget's bindings.
proc default_bindtags {w} {
   bindtags $w [linsert [bindtags $w] 0 DialogDefault]
   foreach child [winfo children $w] {default_bindtags $child}
}

proc finish {{action {}}} {
   global fields vars done
   if {$done} return
   set done 1
   if {$action eq {}} {
      puts CANCEL
   } else {
      puts "RESULT [hex $action]"
      dict for {name field} $fields {
         lassign $field kind id w choices
         if {$kind eq "list"} {
            set value [lindex [$w selection] 0]
         } elseif {$kind eq "choice"} {
            set value [lindex [lindex $choices [$w current]] 0]
         } elseif {$kind eq "multiline"} {
            set value [$w get 1.0 end-1c]
         } else {
            set value $vars($id)
         }
         puts "VALUE [hex $name] [hex $value]"
      }
   }
   flush stdout
   destroy .
}

proc theme {} {
   if {[info exists ::env(PERL_ANYEVENT_MCP_THEME)]} {
      switch -- $::env(PERL_ANYEVENT_MCP_THEME) {
         light - dark {return $::env(PERL_ANYEVENT_MCP_THEME)}
         auto {}
         default {error "PERL_ANYEVENT_MCP_THEME must be auto, light or dark"}
      }
   }
   switch -- [tk windowingsystem] {
      aqua {
         if {![catch {tk::unsupported::MacWindowStyle isdark .} dark]} {
            return [expr {$dark ? "dark" : "light"}]
         }
      }
      win32 {
         if {![catch {
            package require registry
            registry get {HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize} AppsUseLightTheme
         } light]} {
            return [expr {$light ? "light" : "dark"}]
         }
      }
      default {
         set theme [option get . theme Theme]
         if {$theme in {light dark}} {return $theme}
         if {![catch {
            exec gdbus call --session --timeout 1 --dest org.freedesktop.portal.Desktop \
               --object-path /org/freedesktop/portal/desktop \
               --method org.freedesktop.portal.Settings.Read org.freedesktop.appearance color-scheme
         } result] && [regexp {uint32 ([12])\M} $result -> scheme]} {
            return [expr {$scheme == 1 ? "dark" : "light"}]
         }
      }
   }
   return light
}

# Scale the renderer's own dimensions; Tk retains the display's DPI.
proc scaled {args} {
   set result {}
   foreach n $args {lappend result [expr {$n ? max(1, round($n * $::ui_scale)) : 0}]}
   return $result
}

proc palette {} {
   global color font
   if {[theme] eq "dark"} {
      array set color {
      bg       #141e2b
      panel    #202d3d
      well     #111923
      text     #e8eef5
      muted    #aebed0
      selected #dbe8f7
      selectfg #14263a
      accent   #83b9fc
      border   #43556d
      blue     #3165a0
      hover    #407bbf
      warning  #f4c578
      danger   #ffb0ac
      selected_warning #81500b
      selected_danger  #982d32
      alert    #4a2d33
      }
   } else {
      array set color {
         bg       #e9eef5
         panel    #f8fafc
         well     #ffffff
         text     #1b2b40
         muted    #4e6278
         selected #294c73
         selectfg #ffffff
         accent   #235c97
         border   #a5b6c8
         blue     #3165a0
         hover    #407bbf
         warning  #81500b
         danger   #982d32
         selected_warning #f4c578
         selected_danger  #ffb0ac
         alert    #fbe1df
      }
   }
   ttk::style theme use clam
   font configure TkDefaultFont -size [scaled 11]
   font configure TkTextFont -size [scaled 11]
   font configure TkFixedFont -size [scaled 10]
   foreach {name size weight} {
      Heading 20 bold
      Operation 16 bold
      Section 11 bold
      Caption 10 normal
      Eyebrow 10 bold
   } {
      font create $name -family [font actual TkDefaultFont -family] -size [scaled $size] -weight $weight
   }
   ttk::style configure TButton -padding [scaled 12 8] -background $color(panel) -foreground $color(text) -bordercolor $color(border) -lightcolor $color(panel) -darkcolor $color(panel)
   ttk::style map TButton -background [list pressed $color(well) active $color(border)] \
      -bordercolor [list active $color(accent) focus $color(accent)]
   ttk::style configure Accent.TButton -background $color(blue) -foreground white -bordercolor $color(accent) -lightcolor $color(blue) -darkcolor $color(blue)
   ttk::style map Accent.TButton -background [list pressed $color(blue) active $color(hover)]
   ttk::style configure Danger.TButton -background $color(alert) -foreground $color(danger) -bordercolor $color(danger) -lightcolor $color(alert) -darkcolor $color(alert)
   ttk::style map Danger.TButton -background [list pressed $color(well) active $color(border)] \
      -bordercolor [list active $color(danger) focus $color(danger)]

   ttk::style configure TEntry -padding [scaled 6] -fieldbackground $color(well) -foreground $color(text) -insertcolor $color(text) -bordercolor $color(border)
   ttk::style map TEntry -bordercolor [list focus $color(accent) active $color(accent)] -foreground [list disabled $color(muted)] -fieldbackground [list disabled $color(panel)]
   ttk::style configure TCombobox -padding [scaled 6] -fieldbackground $color(well) -foreground $color(text) -background $color(panel) -arrowcolor $color(text) -bordercolor $color(border)
   ttk::style map TCombobox -fieldbackground [list disabled $color(panel) readonly $color(well)] \
      -foreground [list disabled $color(muted) readonly $color(text)] \
      -bordercolor [list focus $color(accent) active $color(accent)]
   option add *TCombobox*Listbox.background $color(panel)
   option add *TCombobox*Listbox.foreground $color(text)
   option add *TCombobox*Listbox.selectBackground $color(blue)
   option add *TCombobox*Listbox.selectForeground white
   ttk::style configure Treeview -background $color(well) -fieldbackground $color(well) -foreground $color(text) \
      -rowheight [expr {[font metrics TkDefaultFont -linespace]+[scaled 10]}] -bordercolor $color(border)
   ttk::style map Treeview -background [list selected $color(blue)] -foreground [list selected white]
   ttk::style configure Treeview.Heading -background $color(panel) -foreground $color(text) -font Section \
      -padding [scaled 5 6]
   ttk::style map Treeview.Heading -background [list active $color(panel)]
   foreach {style bg} {TCheckbutton bg Panel.TCheckbutton panel TRadiobutton bg Panel.TRadiobutton panel} {
      ttk::style configure $style -background $color($bg) -foreground $color(muted) -padding [scaled 7 4] \
         -indicatorsize [scaled 18] -indicatormargin [scaled 0 0 7 0] -indicatorbackground $color(well) \
         -indicatorforeground $color(text) -upperbordercolor $color(border) -lowerbordercolor $color(border)
      ttk::style map $style \
         -background [list selected $color(selected) active $color(border)] \
         -foreground [list selected $color(selectfg) active $color(text) focus $color(text)] \
         -indicatorbackground [list selected $color(selected)] \
         -indicatorforeground [list selected $color(selectfg)] \
         -focuscolor [list selected $color(selectfg) {} $color(accent)]
   }
   foreach style {TRadiobutton Panel.TRadiobutton} {
      ttk::style configure $style -padding [scaled 3 4] -indicatormargin [scaled 0 0 4 0]
   }
   foreach role {strong warning danger} {
      set fg [expr {$role eq "strong" ? $color(text) : $color($role)}]
      set selectedfg [expr {$role eq "strong" ? $color(selectfg) : $color(selected_$role)}]
      foreach style {TCheckbutton Panel.TCheckbutton} {
         ttk::style configure $role.$style -font Section -foreground $fg
         ttk::style map $role.$style -foreground [list selected $selectedfg active $fg focus $fg] \
            -background [list selected $color(selected) active $color(well)]
      }
   }

   foreach {orient sticky} {Vertical ns Horizontal ew} {
      ttk::style layout $orient.TScrollbar [list $orient.Scrollbar.trough -sticky $sticky \
         -children [list $orient.Scrollbar.thumb -expand 1 -sticky $sticky]]
      ttk::style configure $orient.TScrollbar -width [scaled 10] -background $color(border) -troughcolor $color(well) \
         -bordercolor $color(well) -lightcolor $color(border) -darkcolor $color(border)
      ttk::style map $orient.TScrollbar -background [list active $color(accent) disabled $color(well)]
   }
}

proc makelabel {w p bg} {
   global color width labels
   set role [get $p role normal]
   set fg $color(text)
   set font TkDefaultFont
   switch -- $role {
      heading {set font Heading}
      operation {set font Operation}
      strong {set font Section}
      section {set font Section; set fg $color(accent)}
      caption {set font Caption; set fg $color(muted)}
      field {set font Caption}
      eyebrow {set font Eyebrow; set fg $color(accent)}
      warning {set font Section; set fg $color(warning)}
      danger {set font Section; set fg $color(danger)}
      mono {set font TkFixedFont}
   }
   ::label $w -text [get $p text] -background $bg -foreground $fg -font $font \
      -anchor w -justify left -wraplength [expr {$width - [scaled 100]}]
   lappend labels $w
}

proc resize {w newwidth} {
   global width labels
   if {$w ne "." || $newwidth == $width} return
   set width $newwidth
   foreach label $labels {
      if {[winfo exists $label]} {$label configure -wraplength [expr {max([scaled 80], $width - [scaled 100])}]}
   }
}

proc pairs_width {w width} {
   global color
   set left 0
   foreach name [winfo children $w] {
      if {![string match *.name* $name]} continue
      set left [expr {max($left, [font measure Section [$name cget -text]]+[scaled 4])}]
   }
   set left [expr {max([scaled 80], min($left, int($width*0.42)))}]
   foreach name [winfo children $w] {
      if {[string match *.name* $name]} {
         $name configure -wraplength $left
      } else {
         $name configure -wraplength [expr {max([scaled 60],$width-$left-[scaled 16])}]
      }
   }
}

proc button_layout {w width} {
   set children [winfo children $w]
   set minimum 0
   foreach c $children {
      set minimum [expr {max($minimum,[winfo reqwidth $c]+[scaled 7])}]
   }
   set cols [expr {max(1,min([llength $children],$width / max(1,$minimum)))}]
   if {[llength [grid slaves $w]]} {grid forget {*}$children}
   for {set i 0} {$i < [llength $children]} {incr i} {
      grid columnconfigure $w $i -weight [expr {$i < $cols ? 1 : 0}]
      grid [lindex $children $i] -row [expr {$i/$cols}] -column [expr {$i%$cols}] -sticky ew -padx [scaled 3] -pady [scaled 3]
   }
}

proc textview {w p bg} {
   global color
   frame $w -background $bg
   set mono [get $p mono 0]
   set wrap [get $p wrap [expr {$mono ? "none" : "word"}]]
   text $w.t -height [get $p lines 4] -width 52 -wrap $wrap \
      -font [expr {$mono ? "TkFixedFont" : "TkTextFont"}] \
      -background $color(well) -foreground $color(text) \
      -selectbackground $color(blue) -selectforeground white \
      -padx [scaled 10] -pady [scaled 8] -relief flat -borderwidth 0 -highlightthickness 1 \
      -highlightbackground $color(border) -highlightcolor $color(accent) \
      -yscrollcommand [list $w.y set]
   ttk::scrollbar $w.y -orient vertical -command [list $w.t yview]
   grid $w.t $w.y -sticky nsew
   if {$wrap eq "none"} {
      ttk::scrollbar $w.x -orient horizontal -command [list $w.t xview]
      $w.t configure -xscrollcommand [list $w.x set]
      grid $w.x -row 1 -column 0 -sticky ew
   }
   grid rowconfigure $w 0 -weight 1
   grid columnconfigure $w 0 -weight 1
   $w.t insert end [get $p text]
   $w.t configure -state disabled
}

proc detail {p} {
   global color
   if {[winfo exists .detail]} {raise .detail; return}
   set previous [focus]
   toplevel .detail -background $color(bg)
   wm title .detail [get $p label "Details"]
   wm transient .detail .
   frame .detail.body -background $color(bg) -padx [scaled 16] -pady [scaled 16]
   pack .detail.body -fill both -expand 1
   textview .detail.body.text [dict merge $p {mono 1 lines 20}] $color(bg)
   pack .detail.body.text -fill both -expand 1
   ttk::button .detail.body.close -text Close -command [list close_detail $previous]
   pack .detail.body.close -anchor e -pady [scaled 12 0]
   wm geometry .detail [format "%dx%d" [expr {min([scaled 920],[winfo screenwidth .]-80)}] [expr {min([scaled 680],[winfo screenheight .]-80)}]]
   wm protocol .detail WM_DELETE_WINDOW [list close_detail $previous]
   bind .detail <Escape> [list close_detail $previous]
   grab .detail
   focus .detail.body.text.t
}

proc close_detail {previous} {
   destroy .detail
   if {[winfo exists $previous]} {focus $previous}
}

proc scrollsize {canvas inner} {
   $canvas configure -scrollregion [$canvas bbox all]
}

proc scrollwidth {canvas width} {
   $canvas itemconfigure content -width $width
}

proc wheel {w delta} {
   if {[winfo exists $w] && $delta != 0} {$w yview scroll [expr {$delta > 0 ? -1 : 1}] units}
}

# Tab traversal can focus a field outside a canvas's visible area.
proc reveal {w} {
   global scrolls
   if {![winfo exists $w]} return
   foreach scroll $scrolls {
      lassign $scroll canvas inner
      if {![string match "${inner}.*" $w]} continue
      set total [winfo height $inner]
      if {$total <= 0} continue
      set height [winfo height $canvas]
      set y [expr {[winfo rooty $w] - [winfo rooty $canvas]}]
      set bottom [expr {$y + [winfo height $w]}]
      if {$y < 0 || [winfo height $w] > $height} {
         $canvas yview moveto [expr {([winfo rooty $w]-[winfo rooty $inner]) / double($total)}]
      } elseif {$bottom > $height} {
         $canvas yview moveto [expr {([winfo rooty $w]-[winfo rooty $inner]+[winfo height $w]-$height+[scaled 20]) / double($total)}]
      }
   }
}

# Arrow traversal on controls that have no native arrow-key operation.
proc arrow_focus {w} {
   bind $w <Left>  {focus [tk_focusPrev %W]; break}
   bind $w <Up>    {focus [tk_focusPrev %W]; break}
   bind $w <Right> {focus [tk_focusNext %W]; break}
   bind $w <Down>  {focus [tk_focusNext %W]; break}
}

# Compact fields have natural widths. Keep related controls together
# when wrapping, unless the group itself exceeds the available width.
proc flow_layout {w groups width {gap 6}} {
   set x 0
   set y 0
   set height 0
   set gap [scaled $gap]
   foreach group $groups {
      set total [expr {-$gap}]
      foreach child $group {incr total [expr {[winfo reqwidth $child]+$gap}]}
      if {$x > 0 && $x+$total > $width} {
         incr y [expr {$height+[scaled 4]}]
         set x 0
         set height 0
      }
      foreach child $group {
         set cw [expr {min($width,[winfo reqwidth $child])}]
         set ch [winfo reqheight $child]
         if {$x > 0 && $x+$cw > $width} {
            incr y [expr {$height+[scaled 4]}]
            set x 0
            set height 0
         }
         place $child -x $x -y $y -width $cw -height $ch
         incr x [expr {$cw+$gap}]
         set height [expr {max($height,$ch)}]
      }
   }
   $w configure -height [expr {$y+$height}]
}

proc select_value {name value args} {
   global fields vars
   lassign [dict get $fields $name] kind id
   set vars($id) $value
}

proc widget {parent node bg} {
   global color values fields vars buttons next width scrolls
   lassign $node kind p
   set children [lrange $node 2 end]
   set id [incr next]
   set w $parent.w$id
   switch -- $kind {
      vbox - hbox {
         set style [get $p style]
         set pad 0
         if {$style eq "panel"} {set bg $color(panel); set pad [scaled 12]}
         if {$style eq "alert"} {set bg $color(alert); set pad [scaled 12]}
         frame $w -background $bg -padx $pad -pady $pad
         set inner $w
         if {[get $p scroll 0]} {
            canvas $w.c -background $bg -highlightthickness 0 -borderwidth 0 -width [expr {$width-[scaled 70]}] -height [scaled 100] -yscrollincrement [scaled 20]
            ttk::scrollbar $w.s -orient vertical -command [list $w.c yview]
            $w.c configure -yscrollcommand [list $w.s set]
            pack $w.s -side right -fill y
            pack $w.c -side left -fill both -expand 1
            set inner $w.c.inner
            frame $inner -background $bg
            $w.c create window 0 0 -window $inner -anchor nw -tags content
            bind $inner <Configure> [list scrollsize $w.c $inner]
            bind $w.c <Configure> [list scrollwidth $w.c %w]
            lappend scrolls [list $w.c $inner]
         }
         set widgets {}
         set scroll -1
         set allbuttons [expr {$kind eq "hbox" && [llength $children]}]
         foreach child $children {
            set pchild [lindex $child 1]
            if {$kind eq "vbox" && [get $pchild scroll 0] && [get $pchild expand 0]} {set scroll [llength $widgets]}
            if {[lindex $child 0] ne "button"} {set allbuttons 0}
            lappend widgets [list [widget $inner $child $bg] [get $pchild expand 0]]
         }
         if {$allbuttons} {
            button_layout $inner [expr {$width-[scaled 50]}]
            bind $inner <Configure> [list button_layout $inner %w]
         } else {
            # Reserve the footer before giving the scroll area the remaining height.
            if {$scroll >= 0} {
               foreach item [lreverse [lrange $widgets [expr {$scroll+1}] end]] {
                  lassign $item c expand
                  pack $c -side bottom -fill x -pady [scaled 0 7]
               }
               set widgets [lrange $widgets 0 $scroll]
            }
            foreach item $widgets {
               lassign $item c expand
               if {$kind eq "vbox"} {
                  pack $c -side top -fill [expr {$expand ? "both" : "x"}] -expand $expand -pady [scaled 0 7]
               } else {
                  pack $c -side left -fill [expr {$expand ? "both" : "none"}] -expand $expand -padx [scaled 0 7]
               }
            }
         }
      }
      spans {
         frame $w -background $bg
         set groups {}
         set n 0
         foreach run [dict get $p runs] {
            lassign $run text role
            set child $w.r[incr n]
            makelabel $child [dict create text $text role $role] $bg
            lappend groups [list $child]
         }
         flow_layout $w $groups [expr {$width-[scaled 40]}] 2
         bind $w <Configure> [list flow_layout $w $groups %w 2]
      }
      pairs {
         frame $w -background $bg
         set row 0
         foreach pair [dict get $p rows] {
            lassign $pair name desc role
            if {$role ni {warning danger}} {set role text}
            ::label $w.name$row -text $name -font Section -foreground $color($role) -background $bg -justify left -anchor nw
            ::label $w.desc$row -text $desc -font TkDefaultFont -foreground $color(text) -background $bg -justify left -anchor nw
            grid $w.name$row -row $row -column 0 -sticky nw -padx [scaled 0 12] -pady [scaled 3]
            grid $w.desc$row -row $row -column 1 -sticky new -pady [scaled 3]
            incr row
         }
         grid columnconfigure $w 1 -weight 1
         pairs_width $w [expr {$width-[scaled 100]}]
         bind $w <Configure> [list pairs_width $w %w]
      }
      label {makelabel $w $p $bg}
      text {textview $w $p $bg}
      detail {
         ttk::button $w -text [get $p label] -command [list detail $p]
         arrow_focus $w
      }
      button {
         set style [get $p role normal]
         ttk::button $w -text [get $p label] -command [list finish [get $p action]] \
            -style [expr {$style eq "primary" ? "Accent.TButton" : $style eq "danger" ? "Danger.TButton" : "TButton"}]
         if {[get $p explicit 0]} {
            bind $w <Return> break
            bind $w <KP_Enter> break
         }
         arrow_focus $w
         dict set buttons [get $p action] $w
      }
      radio {
         set name [dict get $p name]
         set value [get $values $name]
         set vars($id) $value
         frame $w -background $bg
         ::label $w.label -text "[get $p label]:" -font Section -foreground $color(accent) -background $bg
         set n 0
         set focus {}
         set groups [list [list $w.label]]
         foreach choice [dict get $p choices] {
            lassign $choice v l
            set radio $w.r[incr n]
            ttk::radiobutton $radio -text $l -variable ::vars($id) -value $v \
               -style [expr {$bg eq $color(panel) ? "Panel.TRadiobutton" : "TRadiobutton"}]
            arrow_focus $radio
            if {$v eq $value} {set focus $radio}
            set group [list $radio]
            set remaining {}
            foreach child $children {
               if {[get [lindex $child 1] select_on_edit] eq [list $name $v]} {
                  lappend group [widget $w $child $bg]
               } else {
                  lappend remaining $child
               }
            }
            set children $remaining
            lappend groups $group
         }
         if {$focus eq {}} {error "missing initial radio choice for $name"}
         dict set fields $name [list radio $id $focus {}]
         foreach child $children {
            lappend groups [list [widget $w $child $bg]]
         }
         update idletasks
         flow_layout $w $groups [expr {$width-[scaled 50]}]
         bind $w <Configure> [list flow_layout $w $groups %w]
      }
      list {
         set name [dict get $p name]
         frame $w -background $bg
         set input $w.input
         set columns [dict get $p columns]
         set ids {}
         for {set i 0} {$i < [llength $columns]} {incr i} {lappend ids c$i}
         ttk::treeview $input -show headings -columns $ids -selectmode browse \
            -height [get $p lines 18] -yscrollcommand [list $w.y set] -xscrollcommand [list $w.x set]
         foreach cid $ids column $columns {
            lassign $column title chars
            $input heading $cid -text $title -anchor w
            $input column $cid -width [expr {$chars*[font measure TkDefaultFont 0]+[scaled 12]}] -minwidth [scaled 36] -anchor w
         }
         foreach row [dict get $p rows] {
            $input insert {} end -id [lindex $row 0] -values [lrange $row 1 end]
         }
         set value [get $values $name]
         if {[$input exists $value] && $value ne {}} {
            $input selection set $value
            $input focus $value
            $input see $value
         }
         ttk::scrollbar $w.y -orient vertical -command [list $input yview]
         ttk::scrollbar $w.x -orient horizontal -command [list $input xview]
         grid $input $w.y -sticky nsew
         grid $w.x -row 1 -column 0 -sticky ew
         grid rowconfigure $w 0 -weight 1
         grid columnconfigure $w 0 -weight 1
         dict set fields $name [list list $id $input {}]
      }
      entry - choice - check {
         set name [dict get $p name]
         set value [get $values $name]
         frame $w -background $bg
         set input $w.input
         if {$kind eq "check"} {
            set vars($id) [expr {$value ne {} && $value ne "0"}]
            set style [expr {$bg eq $color(panel) ? "Panel.TCheckbutton" : "TCheckbutton"}]
            set role [get $p role]
            if {$role in {strong warning danger}} {set style $role.$style}
            ttk::checkbutton $input -text [get $p label] -variable ::vars($id) -style $style
            arrow_focus $input
         } else {
            if {![get $p compact 0]} {
               makelabel $w.label [dict create text [get $p label] role [get $p label_role caption]] $bg
               pack $w.label -fill x -pady [scaled 0 3]
            }
            if {$kind eq "entry" && [get $p multiline 0]} {
               set kind multiline
               text $input -height 4 -width 40 -wrap word -undo 1 \
                  -background $color(well) -foreground $color(text) -insertbackground $color(text) \
                  -highlightthickness 1 -highlightbackground $color(border) -highlightcolor $color(accent) \
                  -selectbackground $color(blue) -selectforeground white -relief flat
               $input insert 1.0 $value
               bind $input <Control-Tab> {focus [tk_focusNext %W]; break}
               bind $input <Control-Shift-Tab> {focus [tk_focusPrev %W]; break}
            } elseif {$kind eq "entry"} {
               set vars($id) $value
               ttk::entry $input -textvariable ::vars($id) -width [get $p width 20]
               if {[dict exists $p max]} {
                  $input configure -validate key -validatecommand [list valid_entry [dict get $p max] %P]
               }
            } else {
               set choices [dict get $p choices]
               set labels {}
               set selected -1
               foreach choice $choices {
                  lassign $choice v l
                  if {$v eq $value} {set selected [llength $labels]}
                  lappend labels $l
               }
               if {$selected < 0} {error "missing initial choice for $name"}
               ttk::combobox $input -state readonly -values $labels -width [get $p width 20]
               $input current $selected
            }
         }
         if {$kind eq "check"} {
            pack $input -anchor w
         } else {
            pack $input -fill x
         }
         dict set fields $name [list $kind $id $input [get $p choices]]
         if {[dict exists $p select_on_edit]} {
            set command [linsert [dict get $p select_on_edit] 0 select_value]
            if {$kind eq "entry"} {
               trace add variable ::vars($id) write $command
            } elseif {$kind eq "choice"} {
               bind $input <<ComboboxSelected>> $command
            }
         }
      }
      default {error "unsupported widget: $kind"}
   }
   return $w
}

proc valid_entry {max value} {
   expr {[string length $value] <= $max && ![regexp {[\r\n]} $value]}
}

proc bgerror {message} {
   puts stderr $message
   exit 2
}

proc main {arg} {
   global color values fields vars buttons next done width scrolls labels
   if {[catch {package require Tk} message]} {
      puts stderr $message
      exit 75
   }
   # No remote Tcl evaluation, and no competing registrations of our resource name.
   if {[info commands send] ne {}} {rename send {}}
   if {[tk windowingsystem] eq "x11"} {
      # Tk reads the server resources or .Xdefaults, but omits Xlib's
      # additional environment/host-specific resource file.
      if {[info exists ::env(XENVIRONMENT)]} {
         set file $::env(XENVIRONMENT)
      } else {
         set file ~/.Xdefaults-[info hostname]
      }
      catch {option readfile $file userDefault}
   }
   wm withdraw .
   set done 0
   set next 0
   set fields {}
   set buttons {}
   set scrolls {}
   set labels {}
   set values [get $arg values]
   set ::ui_scale 1.0
   set scale [option get . scale Scale]
   if {[string is double -strict $scale] && $scale > 0 && $scale < Inf} {
      set ::ui_scale $scale
   }
   palette
   set width [expr {min([scaled [get $arg width 820]], [winfo screenwidth .]-60)}]
   . configure -background $color(bg)
   wm title . [dict get $arg title]
   frame .content -background $color(bg) -padx [scaled 20] -pady [scaled 18]
   pack .content -fill both -expand 1
   pack [widget .content [dict get $arg body] $color(bg)] -fill both -expand 1
   update idletasks
   foreach scroll $scrolls {
      lassign $scroll canvas inner
      set available [expr {[winfo screenheight .]-70-[winfo reqheight .]+[winfo reqheight $canvas]}]
      $canvas configure -height [expr {max([scaled 40],min([winfo reqheight $inner]+[scaled 4],$available))}]
   }
   if {[llength $scrolls]} {
      set canvas [lindex [lindex $scrolls 0] 0]
      bind . <Button-4> [list wheel $canvas 1]
      bind . <Button-5> [list wheel $canvas -1]
      bind . <MouseWheel> [list wheel $canvas %D]
      bind . <FocusIn> [list reveal %W]
   }
   update idletasks
   set height [expr {min([winfo reqheight .], [winfo screenheight .]-70)}]
   wm geometry . [format "%dx%d" $width $height]
   bind . <Configure> [list resize %W %w]
   wm minsize . [expr {min([scaled 360],$width)}] [expr {min([scaled 300],$height)}]
   wm protocol . WM_DELETE_WINDOW finish
   bind . <Escape> finish
   set default [get $arg default]
   if {[dict exists $arg default] && ![dict exists $buttons $default]} {
      set script break
      if {$default ne {}} {
         set script "[list default_action %W $default [get $arg default_nonblank]]; break"
      }
      bind DialogDefault <Return> $script
      bind DialogDefault <KP_Enter> $script
      default_bindtags .
   } elseif {[dict exists $buttons $default] && [bind [dict get $buttons $default] <Return>] ne "break"} {
      bind . <Return> [list default_action %W $default]
      bind . <KP_Enter> [list default_action %W $default]
   }
   puts READY
   flush stdout
   wm deiconify .
   if {[dict exists $fields [get $arg focus]]} {
      focus [lindex [dict get $fields [get $arg focus]] 2]
   } elseif {[dict exists $buttons $default]} {
      focus [dict get $buttons $default]
   }
   tkwait window .
   exit
}

# syntax end tcl
