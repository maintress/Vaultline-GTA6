-- Vaultline | unofficial offline Phone Kit app 0.2.1
-- One reserve per playthrough. Positive delta moves bank funds into reserve.
local ui = vise.gameui
local key = "vaultline_v1"
local cap = 999999999
local opened, queued, quote, serial = false, nil, nil, 0
local function log(s) vise.log("[Vaultline] "..tostring(s)) end
local function check(n)
    return type(n)=="number" and n>=0 and n<=cap and n%1==0
end
local function bank(delta)
    local n = vise.native.call("VISE::_ADD_CASH","u32,i64->i64",0x545AA73A,delta)
    if type(n)=="string" and n:match("^0[xX]%x+$") then n=tonumber(n:sub(3),16) end
    assert(check(n),"bank unavailable")
    return n
end
local function read()
    local gen,raw,err = ui.save_get(key)
    assert(type(gen)=="number" and not err, tostring(err or raw or "save unavailable"))
    return gen,raw or ""
end
local function write(gen,raw)
    local ok,err = ui.save_set(key,gen,raw)
    assert(ok==true,tostring(err or "save write refused"))
    local g,s=read()
    assert(g==gen and s==raw,"save check failed")
end
-- balance is the total, including vaults. Only free money can leave Vaultline.
local function encode(s)
    local text=string.format("R2:%d:%s:%.0f:%.0f:%d",s.balance,s.history,s.inflow,s.outflow,s.peak)
    for _,v in ipairs(s.vaults) do
        text=text..string.format("|%s:%d:%d",v.name,v.amount,v.goal)
    end
    return text
end
local function snapshot()
    local gen,raw=read()
    assert(raw:sub(1,1)~="!","unfinished transfer - reload prior save")
    local s={gen=gen,raw=raw,balance=0,history="",inflow=0,outflow=0,peak=0,vaults={},saved=0}
    if raw:sub(1,3)=="R2:" then
        local n,h,i,o,p,tail=raw:match("^R2:(%d+):([%d,%-]*):(%d+):(%d+):(%d+)(.*)$")
        s.balance,s.history,s.inflow,s.outflow,s.peak=tonumber(n),h,tonumber(i),tonumber(o),tonumber(p)
        assert(check(s.balance) and check(s.peak) and s.peak>=s.balance and s.inflow<1e15 and s.outflow<1e15,"invalid totals")
        for name,a,g in tail:gmatch("|([%w _%-]+):(%d+):(%d+)") do
            local amount,goal=tonumber(a),tonumber(g)
            assert(check(amount) and check(goal) and #name<=18 and #s.vaults<3,"invalid vault")
            s.saved=s.saved+amount
            table.insert(s.vaults,{name=name,amount=amount,goal=goal})
        end
        assert(s.saved<=s.balance and encode(s)==raw,"invalid savings record")
    elseif raw~="" then
        local n,h=raw:match("^R1:(%d+):([%d,%-]*)$")
        s.balance,s.history,s.peak=tonumber(n),h,tonumber(n)
        assert(check(s.balance),"invalid reserve data")
    end
    s.bank=bank(0)
    return s
end
local function result(s,msg)
    return {balance=s.balance,bank=s.bank,history=s.history,message=msg or "",
        vaults=s.vaults,saved=s.saved,inflow=s.inflow,outflow=s.outflow,peak=s.peak,revision=s.raw,gen=s.gen}
end
-- Each edit requires the exact snapshot shown on screen. No bank writes here.
local function edit(s,a)
    local op,id,val,name=a[1],a[2],a[3],a[4]
    assert(a[5]==s.raw and a[6]==s.gen,"account changed - refresh")
    assert(check(id) and id<=3,"invalid slot")
    local v=s.vaults[id]
    local msg="Saved"
    if op=="configure" then
        assert(check(val) and type(name)=="string" and name:match("^[%w _%-]+$") and #name<=18 and name:match("%S"),"invalid goal or name")
        if id==0 then
            assert(#s.vaults<3,"vault limit")
            v={amount=0}
            table.insert(s.vaults,v)
        end
        assert(v,"missing vault")
        v.name,v.goal=name,val
    elseif op=="remove" then
        assert(v and v.amount==0,"empty the vault first")
        table.remove(s.vaults,id)
        msg="Vault deleted"
    else
        assert(v and type(val)=="number" and check(math.abs(val)) and val~=0,"invalid amount")
        assert(v.amount+val>=0 and s.saved+val<=s.balance,"insufficient funds")
        if v.amount<v.goal and v.amount+val>=v.goal then msg="Goal reached!" end
        v.amount,s.saved=v.amount+val,s.saved+val
    end
    write(s.gen,encode(s))
    return result(s,msg)
end
local function process(a)
    local op=a[1]
    local old=quote
    quote=nil
    assert(type(ui.save_get)=="function" and type(ui.save_set)=="function","VISE save API missing")
    local s=snapshot()
    if op=="status" then return result(s) end
    if op=="configure" or op=="remove" or op=="move" then return edit(s,a) end
    if op=="review" then
        local d=a[2]
        assert(type(d)=="number" and check(math.abs(d)) and d~=0 and math.abs(d)<=999999,"bad amount")
        if s.balance+d<s.saved or not check(s.bank-d) or not check(s.balance+d) then
            return result(s,"Insufficient funds or account limit.")
        end
        serial=serial+1
        quote={id=serial,time=vise.time.clock(),s=s,d=d}
        local r=result(s)
        r.token=serial
        return r
    end
    if op~="send" or not old or a[2]~=old.id or vise.time.clock()-old.time>30
        or old.s.gen~=s.gen or old.s.raw~=s.raw or old.s.bank~=s.bank then
        return result(s,"Details changed or expired. Review again.")
    end
    local d=old.d
    local target=s.bank-d
    -- Record intent before the only nonzero native call. Never repeat an uncertain debit.
    local pending=string.format("!%d:%d:",s.bank,d)..encode(s)
    write(s.gen,pending)
    local returned=bank(-d)
    local actual=bank(0)
    if actual==s.bank and returned==s.bank then
        write(s.gen,encode(s))
        return result(s,"BuckMe declined the transfer.")
    end
    assert(actual==target and returned==target,"bank check failed - reload prior save")
    local hist=string.format("%d,",d)
    local count=1
    for v in s.history:gmatch("([^,]+),") do
        if count>=3 then break end
        hist=hist..v..","
        count=count+1
    end
    s.bank,s.balance,s.history=target,s.balance+d,hist
    s.peak=math.max(s.peak,s.balance)
    s.inflow=s.inflow+math.max(0,d)
    s.outflow=s.outflow+math.max(0,-d)
    write(s.gen,encode(s))
    log("Transfer verified")
    return result(s,"Transfer complete")
end
local function reply(id,r)
    vise.events.emit("phone_kit.reply",{id=id,ok=true,v=r})
end
-- Only Phone Kit owns the home-screen tile. It can get a refusal while the
-- handset is closed. Ask for the list once on the grid if Vaultline is absent.
local setup={done=false,inside=false,listed=nil,elapsed=0,requested=false}
vise.events.on("phone_kit.host",function(m)
    if type(m)~="table" then return end
    if m.t=="gone" then
        opened,queued,quote,setup.inside=false,nil,nil,false
        return
    end
    if setup.done or m.t~="apps" or type(m.list)~="table" then return end
    local found=false
    for _,a in pairs(m.list) do
        if type(a)=="table" and a.id=="vaultline" then found=true;break end
    end
    if setup.listed~=found then
        setup.listed=found
        log(found and "Host listed vaultline." or "App missing from host list. Check scripts/phone_kit/apps/vaultline/app.json.")
    end
end)
local function checkIcon()
    local phone=ui.phone
    if not phone or type(phone.is_open)~="function" then setup.done=true;return end
    if not phone.is_open() then return end
    if type(ui.available)=="function" and not ui.available() then return end
    if type(vise.native.available)=="function" and not vise.native.available() then return end
    if vise.native.call("VISE::_IS_MISSION_ACTIVE","->b")~=false then return end
    if type(phone.home_apps)=="function" then
        local ok,rows=pcall(phone.home_apps)
        if ok and type(rows)=="table" then
            for _,row in pairs(rows) do
                if type(row)=="table" and row.custom and row.display_name=="Vaultline" then
                    setup.done=true
                    log("Confirmed Vaultline in phone.home_apps.")
                    return
                end
            end
        end
    end
    if not setup.requested then
        setup.requested=true
        log("Requesting one Phone Kit list refresh on the home screen.")
        vise.events.emit("phone_kit.to_host",{t="hello"})
        return
    end
    setup.done=true
    if setup.listed==nil then
        log("No Phone Kit reply. Check phone-kit.asi, host and phone_kit_runtime.luau.")
    elseif setup.listed then
        log("Tile unconfirmed. Check other phone pages and [phone-kit] in vise.log.")
    else
        log("App not listed after retry. Check the vaultline app folder.")
    end
end
vise.events.on("phone_kit.to_host",function(m)
    if type(m)=="table" and (m.t=="open" or m.t=="close") then
        setup.inside=m.t=="open"
        opened=setup.inside and m.app=="vaultline"
        if opened then setup.done=true;log("Phone Kit requested opening vaultline.") end
        queued,quote=nil,nil
    end
end)
vise.events.on("phone_kit.call",function(m)
    if not opened or type(m)~="table" or m.app~="vaultline" or m.fn~="vaultline"
        or type(m.id)~="number" or type(m.args)~="table" then return end
    if not setup.page then setup.page=true;log("Vaultline page contacted Luau.") end
    if queued then reply(m.id,{error="Busy. Check your balances."}) return end
    queued={id=m.id,args=m.args,at=vise.time.clock()}
end)
vise.on_tick(function(dt)
    if not setup.done and not setup.inside then
        setup.elapsed=setup.elapsed+math.max(0,math.min(dt or 0,0.25))
        if setup.elapsed>=(setup.requested and 2 or 0.5) then
            setup.elapsed=0
            local ok,why=pcall(checkIcon)
            if not ok then
                setup.done=true
                log("Icon check unavailable: "..tostring(why):sub(1,110))
            end
        end
    end
    if not queued then return end
    local q=queued
    queued=nil
    if not opened or vise.time.clock()-q.at>2 then quote=nil return end
    local ok,r=pcall(process,q.args)
    if not ok then
        log(r)
        local reason=tostring(r):gsub("^.-:%d+: ","")
        r={error=q.args[1]=="send" and "Transfer unverified. Reload your prior save before continuing." or "Unavailable. "..reason:sub(1,90)}
    end
    reply(q.id,r)
end)
log("0.2.1 ready")
