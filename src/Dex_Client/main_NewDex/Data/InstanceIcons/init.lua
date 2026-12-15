local Icons = require(script.JSON)

--- Returns the position of a class's icon within the sheet.
return function(className: string)
	return Icons[className] or Icons.Configuration
end
