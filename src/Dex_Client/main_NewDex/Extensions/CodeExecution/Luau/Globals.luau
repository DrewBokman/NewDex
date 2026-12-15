-- Names ending in () are functions

local Globals = {}

local function members(list: string)
	local result = {}
	for name, call in string.gmatch(list, "([%w_]+)(%(?%)?)") do
		table.insert(result, { Name = name, Kind = if call == "()" then "Function" else "Field" })
	end
	return result
end

--- Global functions and values, by name, with a kind for completion.
Globals.Values = {}
for name in
	string.gmatch(
		"assert collectgarbage error gcinfo getfenv getmetatable ipairs loadstring newproxy next pairs pcall print"
			.. " rawequal rawget rawlen rawset require select setfenv setmetatable tonumber tostring type typeof unpack"
			.. " xpcall delay spawn wait tick time elapsedTime ElapsedTime settings UserSettings version warn PluginManager",
		"[%w_]+"
	)
do
	Globals.Values[name] = "Function"
end
for name in string.gmatch("game workspace Workspace script shared plugin _G _VERSION Enum", "[%w_]+") do
	Globals.Values[name] = "Global"
end

--- Globals which are deprecated, with what replaces them.
Globals.Deprecated = {
	wait = "task.wait",
	spawn = "task.spawn",
	delay = "task.delay",
	Workspace = "workspace",
	ElapsedTime = "elapsedTime",
}

--- Libraries and the static members of data types, by name.
Globals.Libraries = {
	string = members(
		"byte() char() find() format() gmatch() gsub() len() lower() match() pack() packsize() rep() reverse() split() sub() unpack() upper()"
	),
	table = members(
		"clear() clone() concat() create() find() foreach() foreachi() freeze() getn() insert() isfrozen() maxn() move() pack() remove() sort() unpack()"
	),
	math = members(
		"abs() acos() asin() atan() atan2() ceil() clamp() cos() cosh() deg() exp() floor() fmod() frexp() ldexp() lerp() log() log10() map() max() min() modf() noise() pow() rad() random() randomseed() round() sign() sin() sinh() sqrt() tan() tanh() huge pi"
	),
	task = members("cancel() defer() delay() desynchronize() spawn() synchronize() wait()"),
	coroutine = members("close() create() isyieldable() resume() running() status() wrap() yield()"),
	os = members("clock() date() difftime() time()"),
	debug = members(
		"dumpcodesize() info() profilebegin() profileend() resetmemorycategory() setmemorycategory() traceback()"
	),
	utf8 = members("char() codepoint() codes() graphemes() len() nfcnormalize() nfdnormalize() offset() charpattern"),
	bit32 = members(
		"arshift() band() bnot() bor() btest() bxor() byteswap() countlz() countrz() extract() lrotate() lshift() replace() rrotate() rshift()"
	),
	buffer = members(
		"copy() create() fill() fromstring() len() readf32() readf64() readi16() readi32() readi8() readstring() readu16() readu32() readu8() tostring() writef32() writef64() writei16() writei32() writei8() writestring() writeu16() writeu32() writeu8()"
	),
	vector = members(
		"abs() angle() ceil() clamp() create() cross() dot() floor() magnitude() max() min() normalize() sign() one zero"
	),
	Instance = members("new() fromExisting()"),
	Vector3 = members("new() FromNormalId() FromAxis() zero one xAxis yAxis zAxis"),
	Vector2 = members("new() zero one xAxis yAxis"),
	Vector3int16 = members("new()"),
	Vector2int16 = members("new()"),
	CFrame = members(
		"new() lookAt() lookAlong() fromEulerAngles() fromEulerAnglesXYZ() fromEulerAnglesYXZ() Angles() fromOrientation() fromAxisAngle() fromMatrix() fromRotationBetweenVectors() identity"
	),
	Color3 = members("new() fromRGB() fromHSV() fromHex() toHSV()"),
	BrickColor = members(
		"new() palette() random() White() Gray() DarkGray() Black() Red() Yellow() Green() Blue()"
	),
	UDim = members("new()"),
	UDim2 = members("new() fromScale() fromOffset()"),
	Rect = members("new()"),
	Ray = members("new()"),
	Region3 = members("new()"),
	Region3int16 = members("new()"),
	TweenInfo = members("new()"),
	NumberRange = members("new()"),
	NumberSequence = members("new()"),
	NumberSequenceKeypoint = members("new()"),
	ColorSequence = members("new()"),
	ColorSequenceKeypoint = members("new()"),
	PhysicalProperties = members("new()"),
	Random = members("new()"),
	DateTime = members(
		"now() fromUnixTimestamp() fromUnixTimestampMillis() fromUniversalTime() fromLocalTime() fromIsoDate()"
	),
	RaycastParams = members("new()"),
	OverlapParams = members("new()"),
	Font = members("new() fromEnum() fromName() fromId()"),
	Faces = members("new()"),
	Axes = members("new()"),
	PathWaypoint = members("new()"),
	CatalogSearchParams = members("new()"),
	DockWidgetPluginGuiInfo = members("new()"),
	SharedTable = members(
		"new() clear() clone() cloneAndFreeze() increment() isFrozen() size() update()"
	),
	SecurityCapabilities = members("new() fromCurrent()"),
	Content = members("fromUri() fromObject() none"),
	FloatCurveKey = members("new()"),
	RotationCurveKey = members("new()"),
}

--- The members of values of a type, by type name. Strings have the methods of the string library.
Globals.Types = {
	string = Globals.Libraries.string,
	Vector3 = members(
		"X Y Z Magnitude Unit Abs() Ceil() Floor() Sign() Cross() Angle() Dot() FuzzyEq() Lerp() Max() Min()"
	),
	Vector2 = members("X Y Magnitude Unit Abs() Ceil() Floor() Sign() Cross() Angle() Dot() FuzzyEq() Lerp() Max() Min()"),
	CFrame = members(
		"Position Rotation X Y Z LookVector RightVector UpVector XVector YVector ZVector Inverse() Lerp() Orthonormalize() ToWorldSpace() ToObjectSpace() PointToWorldSpace() PointToObjectSpace() VectorToWorldSpace() VectorToObjectSpace() GetComponents() components() ToEulerAngles() ToEulerAnglesXYZ() ToEulerAnglesYXZ() ToOrientation() ToAxisAngle() FuzzyEq() AngleBetween()"
	),
	Color3 = members("R G B Lerp() ToHSV() ToHex()"),
	BrickColor = members("Name Number Color r g b"),
	UDim = members("Scale Offset"),
	UDim2 = members("X Y Width Height Lerp()"),
	Rect = members("Min Max Width Height"),
	Ray = members("Origin Direction Unit ClosestPoint() Distance()"),
	Region3 = members("CFrame Size ExpandToGrid()"),
	TweenInfo = members("Time EasingStyle EasingDirection RepeatCount Reverses DelayTime"),
	NumberRange = members("Min Max"),
	NumberSequence = members("Keypoints"),
	ColorSequence = members("Keypoints"),
	Random = members("NextInteger() NextNumber() NextUnitVector() Shuffle() Clone()"),
	DateTime = members(
		"UnixTimestamp UnixTimestampMillis ToUniversalTime() ToLocalTime() ToIsoDate() FormatUniversalTime() FormatLocalTime()"
	),
	RaycastResult = members("Instance Position Normal Material Distance"),
	RaycastParams = members(
		"FilterDescendantsInstances FilterType IgnoreWater CollisionGroup RespectCanCollide BruteForceAllSlow AddToFilter()"
	),
	OverlapParams = members(
		"FilterDescendantsInstances FilterType MaxParts CollisionGroup RespectCanCollide BruteForceAllSlow AddToFilter()"
	),
	Font = members("Family Weight Style Bold"),
	RBXScriptSignal = members("Connect() ConnectParallel() Once() Wait()"),
	RBXScriptConnection = members("Connected Disconnect()"),
	EnumItem = members("Name Value EnumType IsA()"),
	Enum = members("GetEnumItems() FromName() FromValue()"),
	Enums = members("GetEnums()"),
}

function Globals.isKnown(name: string): boolean
	return Globals.Values[name] ~= nil or Globals.Libraries[name] ~= nil
end

return Globals
