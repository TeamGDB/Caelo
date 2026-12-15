-- Caelo provides local datagram and stream sinks. The OS owns the IP
-- headers. Pass no address, keys or client configuration into this VM.
VERDICT_DROP, VERDICT_MODIFY = 1, 2
function DLOG() end
function deepcopy(d) return {udp=true, payload=d.payload} end
function apply_fooling(desync, d)
    d=d or desync.dis
    assert(d.udp and not d.ip6)
    if d.ip then d.ip.ip_ttl=tonumber(desync.arg.ip_ttl) end
end
function apply_ip_id(desync, d) assert(not desync.arg.ip_id) end

function probe_ttl(value)
    local d={outgoing=true, arg={ip_ttl=value}, dis={ip={},udp=true}}
    assert(pktmod(nil,d)==VERDICT_MODIFY)
    return d.dis.ip.ip_ttl
end
function desync_timer_name() return "one-shot" end

-- Go waits between packets on the same socket, respecting cancellation.
local delay
function timer_set(_, fn, ms, once, data)
    assert(once and fn=="send_timer_delayed" and ms>0 and ms<=1000)
    delay=ms
    send_timer_delayed(nil,data)
end

local function outgoing(payload, arg)
    return {outgoing=true, l7payload="unknown", dis={udp=true,payload=payload}, arg=arg}
end

-- Pass only a length model. Go always takes the encrypted part from the
-- original packet and checks that any size change stays in the padding.
function plan(size, increment, pad, duplicate, delay_ms, strip)
    local d=outgoing(string.rep("x",size),{payload="all"})
    if increment~=0 then
        d.arg.increment=increment
        d.arg.pattern="pad"
        d.pad=pad
        assert(udplen(nil,d)==VERDICT_MODIFY)
    end
    local copy
    delay=0
    function rawsend_dissect_ipfrag(dis, opts)
        assert(not copy and not opts.ipfrag.ipfrag and dis.udp)
        copy=dis.payload
    end
    if delay_ms>0 then d.arg.delay=delay_ms end
    if duplicate or delay_ms>0 then send(nil,d) end
    local keep=delay_ms==0 or drop(nil,d)~=VERDICT_DROP
    local skip=strip and drop(nil,outgoing("",{payload="all"}))==VERDICT_DROP
    return copy or d.dis.payload, copy~=nil and keep, delay, skip
end

function emit_dht(data, digits)
    local d=outgoing(data,{dn=digits})
    d.l7payload="dht"
    assert(dht_dn(nil,d)==VERDICT_MODIFY)
    emit(d.dis.payload)
end

-- The host resolves markers. Lua receives a length model and cut points,
-- never a real TLS handshake or user payload. The stream sink permits only
-- consecutive ranges covering the entire original write once.
function resolve_multi_pos(data, payload, positions) return positions end
function resolve_range(data, payload, positions) return positions end
function split_plan(method, size, positions)
    local d = {arg={payload="all",pos=positions}, outgoing=true,
               dis={tcp=true,payload=string.rep("x",size)}, l7payload="unknown"}
    if method=="multisplit" then
        assert(multisplit(nil,d)==VERDICT_DROP)
    else
        assert(method=="tcpseg")
        local start=1
        for i=1,#positions+1 do
            local stop=(positions[i] or (size+1))-1
            d.arg.pos={start,stop}
            tcpseg(nil,d)
            start=stop+1
        end
    end
end
