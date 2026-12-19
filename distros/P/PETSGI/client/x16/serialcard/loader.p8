%launcher none
%zeropage basicsafe
%address $2100
%encoding iso
%memtop $8000
%import textio
%import diskio
%import syslib
%import x16net

main {
    const uword ready = $1dff
    const uword page_name = $1e00
    const uword saved_url = $1e20
    const bool forms_enabled = false
    const uword form_body = $1ee0
    ubyte[4] form_length
    str default_url = "http://89.40.31.51/cgi-bin/x16/serialcard/hello-world.cgi"
    ; Build profiles replace only this presentation metadata and default URL.
    str app_title = "HELLO WORLD"
    str app_intro1 = "Your first PETSGI connection"
    str app_intro2 = "A native program, delivered by Perl."
    str app_motif = "*  *  *  *  *  *  *"
    const ubyte app_bg = 6
    const ubyte app_accent = 3
    const uword buffer_size = 4096
    const long maximum_transfer = 524288
    ; A $0801 PRG must end before I/O at $9F00. Its file includes the load address.
    const uword maximum_stub = $9701
    const uword asset_saved = $1dfb
    long content_length
    bool asset
    uword body = memory("response_body", 4096, 0)
    ubyte[192] url
    ubyte[96] endpoint
    ubyte[96] authority
    ubyte[192] header
    ubyte[] crlf = [13,10,0]
    uword path
    uword size
    ubyte net_status
    bool net_failed
    bool launch_stub

    sub start() {
        @(ready) = 0
        @(asset_saved) = 0
        ; A charset mode change through CHROUT also clears the X16 text screen.
        ; Keep the caller's mode intact for resident menu/installer requests.
        if @(page_name) != 0 {
            copy_url(saved_url, &url)
            if parse_url() { stage_page() }
            @(page_name) = 0
            if forms_enabled { @(form_body) = 0 }
            return
        }
        if forms_enabled { @(form_body) = 0 }
        ; The splash is only for the initial entry. Resident requests above
        ; deliberately retain the delivered application's display and ABI.
        copy_url(&default_url, &url)
        txt.iso()
        defer {
            cx16.set_screen_mode(0)
            txt.color2(1,0)
            txt.iso_off()
        }
        repeat {
            welcome()
            ubyte key = txt.waitkey()
            if key == 27 or key == 'q' or key == 'Q' { return }
            if key == 'u' or key == 'U' {
                edit_url()
            } else if key == 13 {
                cx16.set_screen_mode(0)
                txt.iso()
                txt.color2(1,0)
                txt.chrout(147)
                txt.print("Connecting to ")
                txt.print(&url)
                txt.print("...\n")
                if diskio.load_raw("x16net.bin", $8000) == 0 or @($8024) != 88 or @($8025) != 49 or @($8026) != 54 or @($8027) != 78 or @($8028) != 1 {
                    txt.print("Put the matching x16net.bin on device 8.\n")
                } else if not parse_url() {
                    txt.print("Enter http://host[:port]/path using U.\n")
                } else {
                    stage_page()
                    if @(ready) != 0 {
                        copy_url(&url, saved_url)
                        return
                    }
                }
                txt.print("\nPress a key to return, Q or Esc to quit.")
                key = txt.waitkey()
                if key == 27 or key == 'q' or key == 'Q' { return }
            }
        }
    }

    sub centered(str message, ubyte row, ubyte fg, ubyte bg) {
        ubyte length = 0
        while @(message + length) != 0 { length++ }
        txt.color2(fg,bg)
        txt.plot((40-length)/2, row)
        txt.print(message)
    }

    sub band(str message, ubyte row, ubyte fg, ubyte bg) {
        txt.color2(fg,bg)
        txt.plot(0,row)
        repeat 40 { txt.chrout(32) }
        centered(message,row,fg,bg)
    }

    sub welcome() {
        cx16.set_screen_mode(3)
        txt.iso()
        txt.color2(1,0)
        txt.chrout(147)
        band("P E T S G I",1,1,app_bg)
        centered("COMMANDER X16 / SERIAL CARD",3,app_accent,0)
        centered(app_motif,5,app_accent,0)
        band(app_title,7,1,app_bg)
        centered(app_intro1,9,1,0)
        centered(app_intro2,10,1,0)
        centered(app_motif,12,app_accent,0)
        txt.color2(app_accent,0)
        txt.plot(2,14)
        txt.print("DESTINATION (HTTP)")
        txt.color2(1,0)
        ; Display the complete URL even when an alternate endpoint is long.
        ubyte col = 2
        ubyte row = 15
        ubyte i = 0
        txt.plot(col,row)
        bool path_started = false
        while url[i] != 0 {
            ; Put the server and CGI path on separate display lines.
            if not path_started and i > 7 and (url[i] == '/' or url[i] == '?') {
                path_started = true
                if col != 2 {
                    col = 2
                    row++
                    txt.plot(col,row)
                }
            }
            txt.chrout(url[i])
            i++
            col++
            if col == 38 {
                col = 2
                row++
                txt.plot(col,row)
            }
        }
        band("[ RETURN ]   ENTER",22,0,app_accent)
        centered("[ U ]   EDIT URL",24,1,0)
        centered("[ Q / ESC ]   QUIT",25,1,0)
        centered("POWERED BY PERL",28,app_accent,0)
        txt.color2(1,0)
    }

    sub edit_url() {
        copy_url(&url, saved_url)
        cx16.set_screen_mode(0)
        txt.iso()
        txt.color2(1,0)
        txt.chrout(147)
        txt.print("CURRENT URL:\n")
        txt.print(saved_url)
        txt.print("\n\nType HTTP URL; blank or Esc keeps the current URL.\nPETSGI URL? ")
        if not read_url() or url[0] == 0 {
            copy_url(saved_url, &url)
        } else if not parse_url() {
            copy_url(saved_url, &url)
            txt.print("Invalid URL. Press a key to return.")
            void txt.waitkey()
        }
    }

    sub stage_page() {
        if not fetch() { return }
        if asset {
            @(asset_saved) = 1
            ; The caller owns the progress display; do not overwrite it.
        } else if launch_stub {
            @(ready) = 2
        } else {
            @(ready) = 1
        }
    }

    sub copy_url(uword source, uword destination) {
        ubyte i = 0
        while @(source+i) != 0 {
            @(destination+i) = @(source+i)
            i++
        }
        @(destination+i) = 0
    }

    sub read_url() -> bool {
        ubyte n = 0
        repeat {
            ubyte key = txt.waitkey()
            if key == 27 { return false }
            if key == 13 {
                if n == 191 {
                    txt.print("\nURL too long (maximum 190 characters).\n")
                    n = 0
                    txt.print("PETSGI URL? ")
                    continue
                }
                url[n] = 0
                txt.chrout(13)
                return true
            }
            if key == 20 or key == 8 {
                if n > 0 {
                    n--
                    txt.chrout(20)
                }
            } else if key > 32 and key < 127 and n < 191 {
                url[n] = key
                n++
                txt.chrout(key)
            }
        }
    }

    sub parse_url() -> bool {
        str scheme = "http://"
        ubyte i
        for i in 0 to 6 {
            if url[i] != @(&scheme+i) { return false }
        }
        i = 7
        ubyte n = 0
        ubyte host_length = 0
        ubyte digits = 0
        uword port = 0
        bool has_port = false
        while url[i] != 0 and url[i] != '/' and url[i] != '?' {
            ubyte c = url[i]
            if n >= 91 { return false }
            if c == ':' and not has_port and n > 0 {
                has_port = true
            } else if has_port {
                if c < '0' or c > '9' or digits == 5 { return false }
                if port > 6553 or port == 6553 and c > '5' { return false }
                port = port*10 + (c-'0')
                digits++
            } else {
                if not (c >= 'a' and c <= 'z' or c >= 'A' and c <= 'Z' or c >= '0' and c <= '9' or c == '.' or c == '-') {
                    return false
                }
                host_length++
            }
            authority[n] = c
            endpoint[n] = c
            n++
            i++
        }
        if host_length == 0 or has_port and port == 0 { return false }
        authority[n] = 0
        if not has_port {
            endpoint[n] = ':'
            n++
            endpoint[n] = '8'
            n++
            endpoint[n] = '0'
            n++
        }
        endpoint[n] = 0
        path = &url + i
        while url[i] != 0 {
            if url[i] == '#' { return false }
            i++
        }
        return true
    }

    sub fetch() -> bool {
        net_status, net_failed = x16net.init(4, $9fe0)
        if not net_failed { net_status, net_failed = x16net.prepare() }
        if not net_failed { net_status, net_failed = x16net.connect(&endpoint) }
        if net_failed {
            txt.print("Serial connection failed (x16net ")
            txt.print_ub(net_status)
            txt.print(").\n")
            void x16net.shutdown()
            return false
        }
        bool posting = forms_enabled and @(page_name) != 0 and @(form_body) != 0
        bool sent
        if posting { sent = send("POST ") }
        else { sent = send("GET ") }
        if sent and @(path) != '/' { sent = send("/") }
        if sent {
            if @(page_name) == 0 {
                sent = send(path)
            } else {
                sent = send_path() and send("?page=") and send(page_name)
            }
            sent = sent and send(" HTTP/1.0") and send(&crlf)
            sent = sent and send("Host: ") and send(&authority) and send(&crlf)
            sent = sent and send("X-PETSGI-Loader: 4") and send(&crlf)
            if forms_enabled {
                sent = sent and send("X-PETSGI-Forms: 1") and send(&crlf)
                if posting {
                    uword n = 0
                    while n < 255 and @(form_body+n) != 0 { n++ }
                    if n == 255 { sent = false }
                    form_length[0] = (n/100) as ubyte + '0'
                    form_length[1] = (n/10-10*(n/100)) as ubyte + '0'
                    form_length[2] = (n-10*(n/10)) as ubyte + '0'
                    form_length[3] = 0
                    sent = sent and send("Content-Type: application/x-www-form-urlencoded") and send(&crlf)
                    sent = sent and send("Content-Length: ") and send(&form_length) and send(&crlf)
                }
            }
            sent = sent and send("Connection: close") and send(&crlf) and send(&crlf)
            if posting { sent = sent and send(form_body) }
        }
        bool received = false
        if sent { received = response() }
        else { txt.print("HTTP request write failed.\n") }
        void x16net.disconnect()
        void x16net.shutdown()
        return received
    }

    sub send_path() -> bool {
        uword end = path
        while @(end) != 0 and @(end) != '?' { end++ }
        ubyte delimiter = @(end)
        @(end) = 0
        bool okay = send(path)
        @(end) = delimiter
        return okay
    }

    sub send(uword message) -> bool {
        uword start = cbm.RDTIM16()
        while @(message) != 0 {
            net_status, net_failed = x16net.put_byte(@(message))
            if not net_failed { message++ }
            else if net_status != x16net.ERR_AGAIN or cbm.RDTIM16()-start >= 300 {
                return false
            }
        }
        return true
    }

    ; 256 signals EOF, timeout, or a UART error.
    sub receive() -> uword {
        uword start = cbm.RDTIM16()
        repeat {
            net_status, net_failed = x16net.get_byte()
            if not net_failed { return net_status as uword }
            if net_status != x16net.ERR_AGAIN or cbm.RDTIM16()-start >= 300 { return 256 }
        }
    }

    sub read_header_line() -> bool {
        ubyte n = 0
        repeat {
            uword value = receive()
            if value == 13 {
                if receive() != 10 { return false }
                header[n] = 0
                return true
            }
            if value < 32 or value > 126 or n >= 191 { return false }
            header[n] = value as ubyte
            n++
        }
    }

    sub starts_with(str prefix) -> bool {
        ubyte i = 0
        while @(prefix+i) != 0 {
            ubyte c = header[i]
            if c >= 'A' and c <= 'Z' { c += 32 }
            if c != @(prefix+i) { return false }
            i++
        }
        return true
    }

    sub response() -> bool {
        if not read_header_line() or not starts_with("http/1.") {
            txt.print("Missing or invalid HTTP status.\n")
            return false
        }
        if header[8] != ' ' or header[9] != '2' or header[10] != '0' or header[11] != '0' or header[12] != ' ' {
            txt.print("Server returned ")
            txt.print(&header)
            txt.chrout(13)
            return false
        }
        content_length = 0
        launch_stub = false
        asset = false
        bool binary = false
        repeat 32 {
            if not read_header_line() { break }
            if header[0] == 0 {
                if binary and content_length > 0 {
                    if asset { return receive_file("PETSGI-DATA.BIN") }
                    if content_length < 4 or content_length > maximum_stub or not launch_stub and content_length > buffer_size {
                        txt.print("PRG exceeds executable memory limits.\n")
                        return false
                    }
                    size = content_length as uword
                    return receive_file("PETSGI-TMP.PRG")
                }
                break
            }
            if starts_with("content-length:") {
                if content_length != 0 or not parse_size() { break }
            } else if starts_with("content-type:") {
                ubyte i = 13
                while header[i] == ' ' { i++ }
                str type = "application/octet-stream"
                ubyte j = 0
                while @(&type+j) != 0 and header[i] == @(&type+j) {
                    i++
                    j++
                }
                binary = @(&type+j) == 0 and header[i] == 0
            } else if starts_with("x-petsgi-launch:") {
                ubyte launch_pos = 16
                while header[launch_pos] == ' ' { launch_pos++ }
                if launch_stub or asset { break }
                if matches_value(launch_pos, "basic-stub") { launch_stub = true }
                else if matches_value(launch_pos, "asset") { asset = true }
                else { break }
            } else if starts_with("transfer-encoding:") or starts_with("content-encoding:") {
                break
            }
        }
        txt.print("Expected a bounded, binary PRG response.\n")
        return false
    }

    sub matches_value(ubyte pos, str value) -> bool {
        ubyte i = 0
        while @(value+i) != 0 and header[pos] == @(value+i) {
            pos++
            i++
        }
        return @(value+i) == 0 and header[pos] == 0
    }

    sub parse_size() -> bool {
        ubyte i = 15
        while header[i] == ' ' { i++ }
        while header[i] >= '0' and header[i] <= '9' {
            if content_length > maximum_transfer / 10 { return false }
            content_length = content_length*10 + (header[i]-'0')
            i++
        }
        return header[i] == 0 and content_length > 0 and content_length <= maximum_transfer
    }

    sub receive_file(str destination) -> bool {
        str workfile = "PETSGI-PART.TMP"
        uword backup
        ; Recover an interrupted rename before using the work name again.
        ; Each destination has its own backup so a canceled asset cannot restore a PRG.
        if asset { backup = "PETSGI-DATA.OLD" }
        else { backup = "PETSGI-PROG.OLD" }
        if diskio.exists(backup) {
            if not diskio.exists(destination) {
                diskio.rename(backup, destination)
                if diskio.status_code() != 0 { return disk_error() }
            } else {
                diskio.delete(backup)
                void diskio.status_code()
            }
        }
        ; Save every response to a separate work file until all bytes have arrived.
        if not diskio.f_open_w("@:PETSGI-PART.TMP") { return disk_error() }
        long remaining = content_length
        bool okay = true
        while remaining > 0 and okay {
            uword count = buffer_size
            if remaining < buffer_size { count = remaining as uword }
            uword offset
            for offset in 0 to count-1 {
                uword value = receive()
                if value > 255 {
                    txt.print("Incomplete HTTP response.\n")
                    okay = false
                    break
                }
                @(body+offset) = value as ubyte
            }
            if okay and remaining == content_length and not asset {
                okay = valid_program(count)
                if not okay { txt.print("Invalid X16 BASIC PRG.\n") }
            }
            if okay and not diskio.f_write(body, count) { okay = disk_error() }
            remaining -= count
        }
        diskio.f_close_w()
        if diskio.status_code() != 0 { okay = disk_error() }
        if not okay {
            diskio.delete(workfile)
            return false
        }
        bool have_old = diskio.exists(destination)
        if have_old {
            diskio.rename(destination, backup)
            if diskio.status_code() != 0 { return disk_error() }
        }
        diskio.rename(workfile, destination)
        if diskio.status_code() != 0 {
            if have_old { diskio.rename(backup, destination) }
            return disk_error()
        }
        if have_old { diskio.delete(backup) }
        return true
    }

    sub disk_error() -> bool {
        txt.print("Device 8 could not stage the response.\n")
        return false
    }

    sub valid_program(uword available) -> bool {
        if @(body) != 1 or @(body+1) != 8 { return false }
        uword offset = 2
        uword previous = 0
        while offset+2 <= available {
            uword link = mkword(@(body+offset+1), @(body+offset))
            if link == 0 {
                if launch_stub { return offset > 2 and valid_stub(offset) }
                return offset > 2 and offset+2 == size
            }
            if link < $0801 or link >= $9f00 { return false }
            uword next_line = link-$0801+2
            if next_line < offset+6 or next_line+2 > available { return false }
            uword number = mkword(@(body+offset+3), @(body+offset+2))
            if number > 63999 or offset > 2 and number <= previous { return false }
            uword i
            for i in offset+4 to next_line-2 {
                if @(body+i) == 0 { return false }
            }
            if @(body+next_line-1) != 0 { return false }
            offset = next_line
            previous = number
        }
        return false
    }

    sub valid_stub(uword end_of_basic) -> bool {
        uword first_link = mkword(@(body+3), @(body+2))
        if first_link-$0801+2 != end_of_basic or end_of_basic+2 >= size { return false }
        if @(body+6) != $9e { return false }
        uword i = 7
        while i < end_of_basic-1 and @(body+i) == ' ' { i++ }
        uword entry = 0
        while i < end_of_basic-1 and @(body+i) >= '0' and @(body+i) <= '9' {
            if entry > 819 { return false }
            entry = entry*10 + (@(body+i)-'0')
            i++
        }
        while i < end_of_basic-1 and @(body+i) == ' ' { i++ }
        if i < end_of_basic-1 {
            if @(body+i) != ':' { return false }
            i++
            while i < end_of_basic-1 and @(body+i) == ' ' { i++ }
            if @(body+i) != $8f { return false }
        }
        return entry >= $0801+end_of_basic and entry < $07ff+size
    }
}
