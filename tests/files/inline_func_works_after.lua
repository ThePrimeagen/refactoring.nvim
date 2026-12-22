
local x, y, z = 1, 2, 3
if x then
  print(x)
end
y = y + z

local c, d, e = x, y, z
do
  local x, y, z = c + 1, d + 1, e + 1
  if x then
    print(x)
  end
  y = y + z

  local c, d, e = x, y, z
end
