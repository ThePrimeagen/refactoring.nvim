local x, y, z = 1, 2, 3
print(x)
y = y + z


local x, y, z = nil, nil, nil
print(x)
y = y + z

local c, d, e = x, y, z
