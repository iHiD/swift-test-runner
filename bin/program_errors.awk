# Synopsis:
# Turn the errors in Swift's output into error_raised and error_frame_added events, one per line on the output.

# Usage:
# awk -v mode=compile -f bin/program_errors.awk compiler-output
#   One event for each error that swiftc printed, such as
#   main.swift:2:1: error: cannot find 'jump' in scope
# awk -v mode=runtime -v program=path/to/program -f bin/program_errors.awk error-output
#   The fatal error, then the places in main.swift on the stack.
#   The stack's addresses in the program are looked up with addr2line.

# Awks differ in how gsub reads a backslash in the replacement, so this builds the result one character at a time.
function escape(field,    out, i, c) {
    out = ""
    for (i = 1; i <= length(field); i++) {
        c = substr(field, i, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\t") out = out "\\t"
        else if (c == "\r") out = out "\\r"
        else if (c == "\n") out = out "\\n"
        else out = out c
    }
    return out
}

function basename(path) {
    sub(/.*\//, "", path)
    return path
}

# The image has no Swift demangler, so this reads the names from a symbol such as
# $s7Program5RobotV4stepyyF (Robot.step) or $s7Program5firstySiSaySiGF (first).
# A symbol in another form comes back unchanged.
function swift_name(symbol,    rest, name, size) {
    if (index(symbol, "$s7Program") != 1) return symbol
    rest = substr(symbol, 11)
    name = ""
    while (match(rest, /^[0-9]+/)) {
        size = substr(rest, 1, RLENGTH) + 0
        name = name (name == "" ? "" : ".") substr(rest, RLENGTH + 1, size)
        rest = substr(rest, RLENGTH + 1 + size)
        # A struct, class or enum (V, C or O) holds the next name.
        if (rest !~ /^[VCO][0-9]/) break
        rest = substr(rest, 2)
    }
    return name == "" ? symbol : name
}

function trim_end(text) {
    sub(/[ \n]+$/, "", text)
    return text
}

mode == "compile" && /^[^ :]+\.swift:[0-9]+:[0-9]+: error: / {
    errors++
    split($0, parts, ":")
    files[errors] = basename(parts[1])
    lines[errors] = parts[2]
    columns[errors] = parts[3]
    messages[errors] = substr($0, index($0, ": error: ") + 9)
    raws[errors] = $0
    in_error = 1
    next
}

mode == "compile" && /^[^ :]+\.swift:[0-9]+:[0-9]+: (warning|note): / {
    in_error = /: note: / && in_error
}

mode == "compile" && in_error {
    raws[errors] = raws[errors] "\n" $0
}

mode == "compile" {
    output = output (output == "" ? "" : "\n") $0
    next
}

# Swift/ContiguousArrayBuffer.swift:695: Fatal error: Index out of range
mode == "runtime" && /Fatal error: / && message == "" {
    raw = $0
    message = substr($0, index($0, "Fatal error: ") + 13)
    place = substr($0, 1, index($0, ": Fatal error: ") - 1)
    if (basename(place) ~ /^main\.swift:[0-9]+$/) {
        fatal_line = place
        sub(/.*:/, "", fatal_line)
    }
    next
}

# 5    program    0x0000aaaab56a27a4 <unavailable> + 10148
mode == "runtime" && message != "" && /^[0-9]+ +[^ ]+ +0x[0-9a-f]+ / {
    raw = raw "\n" $0
    if ($2 == "program" && $(NF - 1) == "+" && $(NF - 2) == "<unavailable>") {
        # A return address points after the call, so step back into the call itself.
        offsets = offsets " " sprintf("0x%x", $NF - 1)
    }
    next
}

mode == "runtime" && message != "" {
    raw = raw "\n" $0
}

END {
    if (mode == "compile") {
        for (i = 1; i <= errors; i++) {
            print "@error_raised\tcompile\t" lines[i] "\t\t" escape(messages[i]) "\tfile\t" escape(files[i]) "\tstart_column\t" columns[i] "\traw\t" escape(trim_end(raws[i]))
        }
        if (errors == 0 && output != "") print "@error_raised\tcompile\t\t\t" escape(output)
    }
    if (mode == "runtime" && message != "") {
        frames = 0
        if (offsets != "") {
            command = "addr2line --functions --demangle --exe '" program "'" offsets
            while ((command | getline function_name) > 0 && (command | getline place) > 0) {
                file = place
                sub(/:[0-9?]+( .*)?$/, "", file)
                line = place
                sub(/^.*:/, "", line)
                sub(/ .*/, "", line)
                if (basename(file) == "main.swift" && line ~ /^[1-9][0-9]*$/) {
                    function_name = swift_name(function_name)
                    frames++
                    frame_lines[frames] = line
                    frame_names[frames] = function_name
                }
            }
            close(command)
        }
        line = fatal_line != "" ? fatal_line : (frames > 0 ? frame_lines[1] : "")
        event = "@error_raised\truntime\t" line "\tFatal error\t" escape(message)
        if (line != "") event = event "\tfile\tmain.swift"
        print event "\traw\t" escape(trim_end(raw))
        for (i = 1; i <= frames; i++) {
            print "@error_frame_added\t" frame_lines[i] "\tmain.swift\t" escape(frame_names[i])
        }
    }
}
