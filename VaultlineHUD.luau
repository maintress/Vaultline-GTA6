-- Optional Vaultline 0.2 overlay. F9 toggles. Hold F9 + arrows to move.
-- Position resets on script reload. Distances in 1080p reference pixels.
local right, top = 48, 3
local size = 23
local ui = vise.ui
local icon = "phone_kit/apps/vaultline/icon.png"
local visible, held, moved = true, false, false
local elapsed, label, previous = 0, nil, nil
local function readBalance()
    local gen,raw,err = vise.gameui.save_get("vaultline_v1")
    if type(gen)~="number" or err then return nil end
    if not raw or raw=="" then return 0 end
    local n=tonumber(raw:match("^R1:(%d+):[%d,%-]*$"))
    if not n then n=tonumber(raw:match("^R2:(%d+):")) end
    if n and n<=999999999 then return n end
end
local function format(n)
    local s=tostring(n)
    while true do
        local nextText,count=s:gsub("^(%d+)(%d%d%d)","%1,%2")
        if count==0 then return "$"..s end
        s=nextText
    end
end
local down=vise.input.is_down
local function axis(a,b)
    return (down(a) and 1 or 0)-(down(b) and 1 or 0)
end
vise.on_tick(function(dt)
    if down("F9") then
        held=true
        local x,y=axis(37,39),axis(40,38)
        if x~=0 or y~=0 then
            moved,visible=true,true
            local step=math.min(dt,0.05)*90
            right=math.max(size/2,math.min(480,right+x*step))
            top=math.max(0,math.min(500,top+y*step))
        end
    elseif held then
        if not moved then visible=not visible end
        held,moved=false,false
        elapsed=0
    end
    if not visible then return end
    elapsed=elapsed-dt
    if elapsed>0 then return end
    elapsed=0.5
    local ok,n=pcall(readBalance)
    if not ok then n=nil end
    if previous~=n then
        previous=n
        label=n and format(n) or nil
    end
end)
vise.ui.on_hud(function()
    if not visible or not label then return end
    local w,h=ui.viewport_size()
    if w<=0 or h<=0 then return end
    local scale=h/1080
    local x,y,d=w-right*scale,top*scale,size*scale
    local tx=x-d*0.78
    local font=math.max(10,math.floor(21*scale+0.5))
    local _,height=ui.measure_text_px(label,font,2)
    local ty=y+(d-(height>0 and height or font))/2
    ui.draw_text_px(tx+1,ty+1,label,font,0,0,0,1,2,2)
    ui.draw_text_px(tx,ty,label,font,1,1,1,1,2,2)
    if not ui.draw_image(icon,x-d/2,y,d,d,1,1,1,1) then
        ui.draw_text_px(x,ty,"V",font,1,1,1,1,2,1)
    end
end)
vise.log("[VaultlineHUD] F9 toggles. Hold F9 + arrows to move.")
