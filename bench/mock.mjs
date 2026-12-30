// node bench/mock.mjs replies.json [requests.jsonl]
import {createServer} from 'node:http'
import {createHash} from 'node:crypto'
import {appendFileSync, readFileSync, unlinkSync} from 'node:fs'
import {setTimeout as sleep} from 'node:timers/promises'
import assert from 'node:assert/strict'

const [, , file, log = 'bench/requests.jsonl'] = process.argv
const test = file === '--selftest', host = '127.0.0.1'
const paths = ['/v1/chat/completions', '/v1/responses', '/v1/messages', '/v1beta/models/mock:streamGenerateContent?alt=sse']
const logs = test ? `bench/selftest-${process.pid}.jsonl` : log
const scripts = test ? paths.map((_, i) => `回答${i}🌍\n> open 计算器`) : JSON.parse(readFileSync(file, 'utf8'))
let next = 0

function redact(key, value) {
  if (/^(?:x[-_])?(?:api[-_]?key|authorization|access_token|token|secret|key)$/i.test(key)) return undefined
  if (typeof value !== 'string') return value
  const uri = /^data:[^,]*;base64,/i.exec(value)
  if (uri || /^(data|audio|image|base64|file_data|image_base64|b64_json|bytes)$/i.test(key) ||
      (value.length >= 128 && /^[A-Za-z0-9+/]+={0,2}$/.test(value)))
    return Buffer.from(value.slice(uri?.[0].length ?? 0), 'base64').length
  return value
}

const http = createServer(async (req, res) => {
  const route = /^\/v1beta\/models\/[\w.-]+:streamGenerateContent(?:\?alt=sse)?$/.test(req.url)
    ? 3 : paths.indexOf(req.url)
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  let body
  try { body = JSON.parse(Buffer.concat(chunks)) } catch { body = null }
  appendFileSync(logs, JSON.stringify(body, redact) + '\n')
  if (req.method !== 'POST' || route < 0) return res.writeHead(404).end()
  if (!body) return res.writeHead(400).end()
  if (next >= scripts.length) return res.writeHead(409).end()
  const text = scripts[next++], id = 'msg_' + next, model = body.model ?? 'mock'
  const created = Math.floor(Date.now()/1000), thought = '检查画面'
  res.writeHead(200, {'Content-Type':'text/event-stream; charset=utf-8', 'Cache-Control':'no-cache'})
  const data = (obj, event = '') => res.write((event && 'event: '+event+'\n') + 'data: '+JSON.stringify(obj)+'\n\n')
  let sequence = 0
  const event = (type, fields) => data({type, sequence_number:route === 1 ? sequence++ : undefined, ...fields}, type)
  const chat = (delta, finish_reason = null) => data({id, model, created, object:'chat.completion.chunk', choices:[{index:0, delta, finish_reason}]})
  const gem = (part, finishReason) => data({candidates:[{index:0, content:{role:'model', parts:part ? [part] : []}, finishReason}]})
  const response = {id:'resp_'+next, object:'response', model, created_at:created, status:'in_progress', output:[]}
  const item = {type:'message', id, role:'assistant', status:'in_progress', content:[]}
  const part = {type:'output_text', text:'', annotations:[]}
  const at = {item_id:id, output_index:1, content_index:0}
  const block = (index, delta) => event('content_block_delta', {index, delta})
  if (!route) {
    chat({role:'assistant'})
    chat({reasoning_content:thought})
  } else if (route === 1) {
    event('response.created', {response})
    const reasoning = {id:'rs_'+next, type:'reasoning', summary:[]}
    event('response.output_item.added', {output_index:0, item:reasoning})
    event('response.reasoning_text.delta', {output_index:0, item_id:reasoning.id, content_index:0, delta:thought})
    reasoning.content = [{type:'reasoning_text', text:thought}]
    response.output.push(reasoning)
    event('response.output_item.done', {output_index:0, item:reasoning})
    event('response.output_item.added', {output_index:1, item})
    event('response.content_part.added', {...at, part})
  } else if (route === 2) {
    event('message_start', {message:{id, model, type:'message', role:'assistant', content:[], stop_reason:null, stop_sequence:null, usage:{input_tokens:1, output_tokens:0}}})
    event('content_block_start', {index:0, content_block:{type:'thinking', thinking:''}})
    block(0, {type:'thinking_delta', thinking:thought})
    block(0, {type:'signature_delta', signature:'bW9jaw=='})
    event('content_block_stop', {index:0})
    event('content_block_start', {index:1, content_block:{type:'text', text:''}})
  } else gem({thought:true, text:thought})
  const chars = [...text]
  for (let i = 0; i < chars.length;) {
    await sleep(15)
    if (res.destroyed) return
    const delta = chars.slice(i, i += 1 + Math.floor(Math.random()*4)).join('')
    if (!route) chat({content:delta})
    else if (route === 1) event('response.output_text.delta', {...at, delta, logprobs:[]})
    else if (route === 2) block(1, {type:'text_delta', text:delta})
    else gem({text:delta})
  }
  if (!route) {
    chat({}, 'stop')
    res.write('data: [DONE]\n\n')
  } else if (route === 1) {
    part.text = text
    item.content.push(part)
    item.status = response.status = 'completed'
    response.output.push(item)
    event('response.output_text.done', {...at, text, logprobs:[]})
    event('response.content_part.done', {...at, part})
    event('response.output_item.done', {output_index:1, item})
    event('response.completed', {response})
  } else if (route === 2) {
    event('content_block_stop', {index:1})
    event('message_delta', {delta:{stop_reason:'end_turn', stop_sequence:null}, usage:{output_tokens:chars.length}})
    event('message_stop')
  } else gem(null, 'STOP')
  res.end()
})

const services = ['openai','grok','qwen','gemini']
const ws = createServer((req,res) => res.writeHead(404).end())
ws.on('upgrade', (req, socket, head) => {
  const service = /^\/(\w+)(?:\?model=[\w.-]+)?$/.exec(req.url)?.[1]
  if (!services.includes(service)) return socket.end('HTTP/1.1 404 Not Found\r\n\r\n')
  const key = req.headers['sec-websocket-key']
  if (!key || req.headers['sec-websocket-version'] !== '13' || req.headers.upgrade.toLowerCase() !== 'websocket')
    return socket.end('HTTP/1.1 400 Bad Request\r\n\r\n')
  const accept = createHash('sha1').update(key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64')
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+'\r\n\r\n')
  function frame(op, bytes) {
    const n = bytes.length, h = Buffer.alloc(n < 126 ? 2 : n < 65536 ? 4 : 10)
    h[0] = 128 | op
    h[1] = n < 126 ? n : n < 65536 ? 126 : 127
    if (h.length === 4) h.writeUInt16BE(n, 2)
    if (h.length === 10) h.writeBigUInt64BE(BigInt(n), 2)
    socket.write(Buffer.concat([h, bytes]))
  }
  const receive = session(service, obj => frame(1, Buffer.from(JSON.stringify(obj))), socket)
  let buf = Buffer.alloc(0), parts = []
  function read(chunk) {
    buf = Buffer.concat([buf, chunk])
    while (buf.length >= 2 && !socket.writableEnded) {
      const fin = buf[0] & 128, op = buf[0] & 15, size = buf[1] & 127
      if (buf[0] & 112 || !(buf[1] & 128) || ![0,1,2,8,9,10].includes(op) ||
          (op >= 8 ? !fin || size > 125 : (op === 0) !== !!parts.length)) return socket.destroy()
      const p = size < 126 ? 2 : size === 126 ? 4 : 10
      if (buf.length < p+4) return
      const n = p === 2 ? size : p === 4 ? buf.readUInt16BE(2) : Number(buf.readBigUInt64BE(2))
      if (buf.length < p+4+n) return
      const payload = buf.subarray(p+4, p+4+n)
      for (let i=0; i<n; i++) payload[i] ^= buf[p+(i&3)]
      buf = buf.subarray(p+4+n)
      if (op === 8) { frame(8,payload); return socket.end() }
      if (op === 9) frame(10,payload)
      if (op >= 8) continue
      parts.push(payload)
      if (fin) {
        let msg
        try { msg = JSON.parse(Buffer.concat(parts)) } catch { return socket.destroy() }
        parts = []
        receive(msg)
      }
    }
  }
  socket.on('error', () => socket.destroy()).on('data', read)
  read(head)
})

const lines = '> open 计算器\n> click 500 500 等于'
function tone(rate, seconds) {
  const bytes = Buffer.alloc(rate*seconds*2)
  for (let i=0; i<bytes.length/2; i++) bytes.writeInt16LE(900*Math.sin(2*Math.PI*250*i/rate), i*2)
  return bytes.toString('base64')
}
const pcm = tone(24000, .04)
function session(service, send, socket) {
  const live = service === 'gemini', qwen = service === 'qwen'
  const audio = qwen ? 'response.audio' : 'response.output_audio'
  const emit = (type, fields) => send({event_id:'evt_'+ ++seq, type, ...fields})
  const content = serverContent => send({serverContent})
  let seq = 0, turn = 0, rate = qwen || live ? 16000 : 24000
  let ready = false, samples = 0, elapsed = 0, pending, finish
  const config = {id:'sess_mock', object:'realtime.session', model:({openai:'gpt-realtime-2.1',grok:'grok-voice-latest',qwen:'qwen3.5-omni-flash-realtime'})[service]}
  if (!live) emit('session.created', {session:config})
  if (service === 'grok') emit('conversation.created', {conversation:{id:'conv_mock',object:'realtime.conversation'}})
  socket.on('close', () => { finish = null })

  async function speak(closing) {
    const id = 'resp_'+ ++turn, item_id = 'msg_'+turn
    const response = {id, object:'realtime.response', status:'in_progress', output:[]}
    const pos = {response_id:id, output_index:0}, at = {...pos, item_id, content_index:0}
    const part = {type:qwen ? 'audio' : 'output_audio', transcript:''}
    const item = {id:item_id, type:'message', role:'assistant', status:'in_progress', content:[]}
    if (!live) {
      emit('response.created', {response})
      emit('response.output_item.added', {...pos, item})
      emit('response.content_part.added', {...at, part})
    }
    function end(reason) {
      finish = null
      if (live) {
        if (reason) content({interrupted:true})
        else if (closing) content({generationComplete:true})
        if (reason || closing) content({turnComplete:true, interactionStatus:'IDLE'})
        else {
          pending = 'call_'+turn
          send({toolCall:{functionCalls:[{name:'act', id:pending, args:{lines}}]}})
        }
        return
      }
      emit(audio+'.done', at)
      emit(audio+'_transcript.done', {...at, transcript:part.transcript})
      emit('response.content_part.done', {...at, part})
      item.status = reason ? 'incomplete' : 'completed'
      item.content.push(part)
      response.output.push(item)
      emit('response.output_item.done', {...pos, item})
      if (!reason && !closing) {
        pending = 'call_'+turn
        const call = {type:'function_call', id:'fc_'+turn, name:'act', call_id:pending, arguments:'', status:'in_progress'}
        const index = {response_id:id, output_index:1}
        const args = {...index, item_id:call.id, call_id:pending}
        emit('response.output_item.added', {...index, item:call})
        call.arguments = JSON.stringify({lines})
        emit('response.function_call_arguments.delta', {...args, delta:call.arguments})
        emit('response.function_call_arguments.done', {...args, name:'act', arguments:call.arguments})
        call.status = 'completed'
        emit('response.output_item.done', {...index, item:call})
        response.output.push(call)
      }
      response.status = reason ? 'cancelled' : 'completed'
      response.status_details = reason ? {type:'cancelled', reason} : null
      emit('response.done', {response})
    }
    finish = end
    const words = closing ? '好了。' : '我来打开计算器。'
    for (let i=0; i<words.length*4; i++) {
      if (finish !== end) return
      if (i%4 === 0) {
        const delta = words[i/4]
        part.transcript += delta
        if (live) content({outputTranscription:{text:delta}})
        else emit(audio+'_transcript.delta', {...at, delta})
      }
      if (live) content({modelTurn:{role:'model', parts:[{inlineData:{mimeType:'audio/pcm;rate=24000', data:pcm}}]}})
      else emit(audio+'.delta', {...at, delta:pcm})
      await sleep(40)
    }
    if (finish === end) end()
  }

  let started = false, item_id, last = 0, tail = false
  function input(data) {
    const bytes = Buffer.from(data,'base64')
    const n = bytes.length >> 1
    elapsed += n
    let power = 0
    for (let i=0; i<n; i++) power += bytes.readInt16LE(2*i)**2
    if (!n || power < n*128**2) { tail = false; return }
    const now = Date.now()
    if (tail && (finish || pending) && now-last < 120 && n < rate/5) { last = now; return }
    tail = false
    last = now
    samples += n
    if (!started && (finish || pending || samples >= rate*.98)) {
      started = true
      item_id = 'user_'+(turn+1)
      const start = (elapsed-samples)/rate
      if (live) {
        send({voiceActivity:{type:'ACTIVITY_START', audioOffset:start+'s'}})
        if (pending) send({toolCallCancellation:{ids:[pending]}})
      } else emit('input_audio_buffer.speech_started', {item_id, audio_start_ms:Math.round(start*1000)})
      pending = null
      finish?.('turn_detected')
    }
    if (samples < rate*.98) return
    samples = 0
    started = false
    tail = n < rate/5
    const transcript = '打开计算器，点击等于。'
    if (live) {
      send({voiceActivity:{type:'ACTIVITY_END', audioOffset:elapsed/rate+'s'}})
      content({inputTranscription:{text:transcript, finished:true}})
    } else {
      emit('input_audio_buffer.speech_stopped', {item_id, audio_end_ms:Math.round(elapsed*1000/rate)})
      emit('input_audio_buffer.committed', {item_id, previous_item_id:null})
      const item = {id:item_id, type:'message', role:'user', status:'completed', content:[{type:'input_audio',transcript:null}]}
      emit(qwen ? 'conversation.item.created' : 'conversation.item.added', {item, previous_item_id:null})
      emit('conversation.item.input_audio_transcription.completed', {item_id, content_index:0, transcript})
    }
    speak(false)
  }
  return msg => {
    if (live ? msg.setup : msg.type === 'session.update') {
      ready = true
      if (live) send({setupComplete:{}})
      else {
        Object.assign(config,msg.session)
        const format = config.audio?.input?.format
        rate = format?.rate ?? format?.sample_rate ?? rate
        emit('session.updated', {session:config})
      }
      return
    }
    if (!ready) return
    if (live) {
      const blob = msg.realtimeInput?.audio ?? msg.realtimeInput?.mediaChunks?.find(x => x.mimeType.startsWith('audio/'))
      if (blob) {
        rate = Number(/rate=(\d+)/.exec(blob.mimeType)?.[1] ?? 16000)
        input(blob.data)
      }
      if (!pending || !msg.toolResponse?.functionResponses?.some(x => x.id === pending && x.response)) return
    } else {
      if (msg.type === 'input_audio_buffer.append') return input(msg.audio)
      if (msg.type === 'response.cancel') return finish?.('client_cancelled')
      if (!pending || msg.type !== 'conversation.item.create' || msg.item?.type !== 'function_call_output' ||
          msg.item.call_id !== pending || msg.item.output == null) return
    }
    pending = null
    speak(true)
  }
}

function socketCheck(service) {
  const live = service === 'gemini', rate = service === 'openai' ? 24000 : 16000
  const prefix = service === 'qwen' ? 'response.audio' : 'response.output_audio'
  return new Promise((resolve,reject) => {
    const client = new WebSocket('ws://'+host+':8792/'+service)
    const send = obj => client.send(JSON.stringify(obj))
    const timer = setTimeout(() => { client.close(); reject(Error(service+' timeout')) }, 9000)
    const burst = data => send(live ? {realtimeInput:{audio:{mimeType:'audio/pcm;rate=16000',data}}} : {type:'input_audio_buffer.append', audio:data})
    let began = 0, heard = 0, cut = false, closing = false, interrupted = false, audio = 0, answer = ''
    client.onopen = () => send(live ? {setup:{model:'models/mock'}} :
      {type:'session.update',session:{audio:{input:{format:{rate}}},turn_detection:{type:'server_vad'}}})
    client.onerror = () => reject(Error(service))
    client.onmessage = e => {
      try {
        const msg = JSON.parse(e.data), t = msg.type, c = msg.serverContent
        if (live ? msg.setupComplete : t === 'session.updated') {
          burst(Buffer.alloc(64000).toString('base64'))
          burst(tone(rate,1))
        }
        if (live ? msg.voiceActivity?.type === 'ACTIVITY_START' : t === 'input_audio_buffer.speech_started') began++
        if (live ? c?.inputTranscription?.text : t === 'conversation.item.input_audio_transcription.completed' && msg.transcript) heard++
        if (live ? c?.interrupted : t === 'response.done' && msg.response.status === 'cancelled') {
          assert.equal(began,2)
          interrupted = true
          answer = ''
          audio = 0
        }
        if (live ? c?.outputTranscription : t === prefix+'_transcript.delta') answer += live ? c.outputTranscription.text : msg.delta
        const chunk = live ? c?.modelTurn?.parts[0].inlineData.data : t === prefix+'.delta' && msg.delta
        if (chunk) {
          audio += Buffer.from(chunk,'base64').length
          if (!cut) { cut = true; burst(tone(rate,1)) }
        }
        const call = live ? msg.toolCall?.functionCalls[0] : t === 'response.function_call_arguments.done' && msg
        if (call) {
          assert(interrupted && heard === 2 && audio === 32*1920 && answer === '我来打开计算器。')
          assert.equal(call.name,'act')
          assert.equal((live ? call.args : JSON.parse(call.arguments)).lines, lines)
          answer = ''
          audio = 0
          const result = live ? {toolResponse:{functionResponses:[{id:call.id, name:'act', response:{result:'好'}}]}} :
            {type:'conversation.item.create', item:{type:'function_call_output',call_id:call.call_id,output:'好'}}
          setTimeout(() => { closing = true; send(result) },80)
        }
        if (closing && (live ? c?.turnComplete : t === 'response.done' && msg.response.status === 'completed')) {
          assert(answer === '好了。' && audio === 12*1920)
          clearTimeout(timer)
          client.close()
          console.log('ok /'+service)
          resolve()
        }
      } catch (err) { clearTimeout(timer); client.close(); reject(err) }
    }
  })
}

http.listen(8791, host)
ws.listen(8792, host)
if (test) {
  try {
    for (const [i,path] of paths.entries()) {
      const res = await fetch('http://'+host+':8791'+path, {method:'POST',body:'{"image_url":"data:image/jpeg;base64,YWJj"}'})
      assert(res.ok && res.headers.get('content-type').startsWith('text/event-stream'))
      const rows = (await res.text()).split('\n').filter(x => x.startsWith('data: {')).map(x => JSON.parse(x.slice(6)))
      const events = rows.map(x => [x.choices?.[0].delta.content, x.type === 'response.output_text.delta' ? x.delta : '',
        x.delta?.text, x.candidates?.[0].content.parts.filter(p=>!p.thought).map(p=>p.text).join('')][i])
      assert.equal(events.join(''), scripts[i])
      assert(rows.some(x => JSON.stringify(x).includes('检查画面')))
      console.log('ok '+path)
    }
    assert(readFileSync(logs,'utf8').trim().split('\n').every(line => JSON.parse(line).image_url === 3))
    for (const path of ['/wrong','/v1/messages?bad=1'])
      assert.equal((await fetch('http://'+host+':8791'+path,{method:'POST',body:'{}'})).status,404)
    console.log('ok 404 + JSONL')
    await Promise.all(services.map(socketCheck))
  } finally {
    http.close()
    ws.close()
    unlinkSync(logs)
  }
}
