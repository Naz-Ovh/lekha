#+build linux
package sys

import "base:runtime"
import "core:io"
import "core:os"
import "core:strings"

// Reads at most max_bytes from path; a larger file returns Buffer_Full.
read_file :: proc(path: string, max_bytes: int, allocator := context.allocator) -> (data: []byte, err: os.Error) {
	if max_bytes < 0 {
		return nil, os.General_Error.Invalid_File
	}
	f, oerr := os.open(path)
	if oerr != nil {
		return nil, oerr
	}
	defer {
		if cerr := os.close(f); cerr != nil && err == nil {
			err = cerr
		}
	}

	buf := make([dynamic]byte, allocator)
	chunk: [4096]byte
	total := 0
	for {
		remaining := max_bytes - total
		want := len(chunk)
		if remaining < want {
			want = remaining + 1
		}
		n, rerr := os.read(f, chunk[:want])
		if n < 0 || n > want {
			delete(buf)
			return nil, io.Error.Negative_Read
		}
		if n > 0 {
			if total + n > max_bytes {
				delete(buf)
				return nil, io.Error.Buffer_Full
			}
			added, aerr := append(&buf, ..chunk[:n])
			if aerr != nil {
				delete(buf)
				return nil, aerr
			}
			if added != n {
				delete(buf)
				return nil, runtime.Allocator_Error.Out_Of_Memory
			}
			total += n
		}
		if rerr == .EOF {
			return buf[:], nil
		}
		if rerr != nil {
			delete(buf)
			return nil, rerr
		}
		if n == 0 {
			delete(buf)
			return nil, io.Error.No_Progress
		}
	}
}

@(private)
split_parent :: proc(path: string) -> (dir: string, ok: bool) {
	if len(path) == 0 {
		return "", false
	}
	last := -1
	for i in 0 ..< len(path) {
		if path[i] == '/' {
			last = i
		}
	}
	if last < 0 {
		return ".", true
	}
	if last == len(path) - 1 {
		return "", false
	}
	if last == 0 {
		return "/", true
	}
	return path[:last], true
}

@(private)
write_all :: proc(f: ^os.File, data: []byte) -> os.Error {
	written := 0
	for written < len(data) {
		n, err := os.write(f, data[written:])
		if n < 0 || n > len(data) - written {
			return io.Error.Invalid_Write
		}
		written += n
		if err != nil {
			return err
		}
		if n == 0 {
			return io.Error.Short_Write
		}
	}
	return nil
}

@(private)
remove_temp :: proc(tmp: string) -> os.Error {
	err := os.remove(tmp)
	if err == .Not_Exist {
		return nil
	}
	return err
}

// Replaces path via path.tmp: mkdir -p (0700), write, fsync, rename, fsync dir.
write_atomic :: proc(path: string, data: []byte) -> os.Error {
	dir, ok := split_parent(path)
	if !ok {
		return os.General_Error.Invalid_Path
	}
	if dir != "." {
		if err := os.make_directory_all(dir, os.perm(0o700)); err != nil && err != .Exist {
			return err
		}
	}

	tmp, terr := strings.concatenate({path, ".tmp"})
	if terr != nil {
		return terr
	}
	defer delete(tmp)

	f, oerr := os.open(tmp, {.Write, .Create, .Trunc}, os.perm(0o600))
	if oerr != nil {
		return oerr
	}
	werr := write_all(f, data)
	if werr == nil {
		werr = os.sync(f)
	}
	cerr := os.close(f)
	if werr != nil {
		rerr := remove_temp(tmp)
		if rerr != nil {
			return rerr
		}
		return werr
	}
	if cerr != nil {
		rerr := remove_temp(tmp)
		if rerr != nil {
			return rerr
		}
		return cerr
	}

	if rerr := os.rename(tmp, path); rerr != nil {
		cerr = remove_temp(tmp)
		if cerr != nil {
			return cerr
		}
		return rerr
	}

	df, derr := os.open(dir, {.Read})
	if derr != nil {
		return derr
	}
	serr := os.sync(df)
	cerr = os.close(df)
	if serr != nil {
		return serr
	}
	return cerr
}
