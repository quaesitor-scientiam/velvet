module bytes

// crc32_sum returns the CRC32 (IEEE) checksum of the given byte slice.
// Uses the standard IEEE polynomial (0xEDB88320 reflected), identical to
// the checksum used by zip, gzip, and Ethernet.
// The lookup table is computed inline to avoid module-level mutable state.
pub fn crc32_sum(data []u8) u32 {
	poly := u32(0xEDB88320)
	// Build the 256-entry lookup table.
	mut table := [256]u32{}
	for i := u32(0); i < 256; i++ {
		mut val := i
		for _ in 0 .. 8 {
			if val & 1 != 0 {
				val = (val >> 1) ^ poly
			} else {
				val >>= 1
			}
		}
		table[i] = val
	}
	// Compute the checksum.
	mut crc := u32(0xFFFFFFFF)
	for b in data {
		crc = (crc >> 8) ^ table[(crc ^ u32(b)) & 0xFF]
	}
	return crc ^ 0xFFFFFFFF
}
