--!strict
--!native
--!optimize 2

-- Two-lane rolling hash over numbers, used for cache keys and tile signatures.
-- Lanes stay below 2^32 and multipliers below 2^21, so every step is exact in a double.
local Hash = {}

Hash.SEED1 = 2166136261
Hash.SEED2 = 1013904223

-- Mixes a real number, keeping 1/1024 precision.
function Hash.mix(h1: number, h2: number, value: number): (number, number)
	local q = (value * 1024 + 0.5) // 1
	return (h1 * 1664525 + q) % 4294967296, (h2 * 1103515 + q * 3 + 12345) % 4294967296
end

-- Folds another hash in. Both lanes must already be below 2^32.
function Hash.fold(h1: number, h2: number, a: number, b: number): (number, number)
	return (h1 * 1664525 + a) % 4294967296, (h2 * 1103515 + b) % 4294967296
end

-- Collapses both lanes into one 53-bit table key.
function Hash.key(h1: number, h2: number): number
	return h1 * 2097152 + h2 % 2097152
end

return Hash
