import Foundation
import llama

/// Exécute un LLM GGUF en local avec llama.cpp (Metal sur Apple Silicon).
/// Aucune requête réseau : le texte ne quitte jamais le Mac.
actor LlamaRunner {
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocab: OpaquePointer?
    private(set) var loadedPath: String?
    /// Vrai si la dernière génération n'a pas atteint la fin du texte (limite de tokens, erreur) : sortie tronquée.
    private(set) var lastIncomplete = false

    private static let backendReady: Void = { llama_backend_init() }()

    func load(path: String, contextSize: UInt32 = 4096) throws {
        if loadedPath == path, context != nil { return }
        unload()
        _ = Self.backendReady

        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = 99
        guard let m = llama_model_load_from_file(path, modelParams) else {
            throw MurmureError.llm(tr("impossible de charger le modèle.", "couldn't load the model."))
        }
        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = contextSize
        ctxParams.n_batch = contextSize
        let threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
        ctxParams.n_threads = threads
        ctxParams.n_threads_batch = threads
        guard let c = llama_init_from_model(m, ctxParams) else {
            llama_model_free(m)
            throw MurmureError.llm(tr("impossible de créer le contexte.", "couldn't create the context."))
        }
        model = m
        context = c
        vocab = llama_model_get_vocab(m)
        loadedPath = path
    }

    func unload() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil; model = nil; vocab = nil; loadedPath = nil
    }

    /// `deadline` : au-delà, la génération s'arrête et lève une erreur (le texte partiel n'est pas utilisable).
    func generate(messages: [(role: String, content: String)], maxTokens: Int, temperature: Float = 0,
                  deadline: Date? = nil) throws -> String {
        guard let model, let context, let vocab else { throw MurmureError.llm(tr("modèle non chargé.", "model not loaded.")) }

        let prompt = formatChat(model: model, messages: messages)
        var tokens = tokenize(vocab: vocab, text: prompt)
        let nCtx = Int(llama_n_ctx(context))
        guard tokens.count + maxTokens < nCtx else { throw MurmureError.llm(tr("texte trop long pour le modèle local.", "text too long for the local model.")) }

        llama_memory_clear(llama_get_memory(context), true)

        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(sampler) }
        if temperature > 0.05 {
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max)))
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        }

        var status = tokens.withUnsafeMutableBufferPointer { buf in
            llama_decode(context, llama_batch_get_one(buf.baseAddress, Int32(buf.count)))
        }
        guard status == 0 else { throw MurmureError.llm(tr("échec du décodage (\(status)).", "decoding failed (\(status)).")) }

        var output = [UInt8]()
        var piece = [CChar](repeating: 0, count: 256)
        lastIncomplete = true
        for _ in 0..<maxTokens {
            if let deadline, Date() > deadline { throw MurmureError.llm(tr("délai dépassé.", "timed out.")) }
            var token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { lastIncomplete = false; break }
            let n = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if n > 0 { output += piece[0..<Int(n)].map { UInt8(bitPattern: $0) } }
            status = llama_decode(context, llama_batch_get_one(&token, 1))
            if status != 0 { break }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Génération gloutonne accélérée pour un texte qui recopie surtout son entrée (nettoyage de dictée) :
    /// à chaque pas, on propose les tokens qui suivent, dans le prompt, les derniers tokens produits
    /// (« prompt lookup »), et le modèle les vérifie en un seul passage. Un token proposé n'est gardé que
    /// s'il est exactement celui que le modèle aurait choisi : la sortie est identique à `generate` à
    /// température nulle, en trois à cinq fois moins de passages.
    func generateCopying(messages: [(role: String, content: String)], maxTokens: Int, deadline: Date? = nil,
                         draftLength: Int = 10) throws -> String {
        guard let model, let context, let vocab else { throw MurmureError.llm(tr("modèle non chargé.", "model not loaded.")) }
        let prompt = formatChat(model: model, messages: messages)
        var tokens = tokenize(vocab: vocab, text: prompt)
        let nCtx = Int(llama_n_ctx(context))
        guard tokens.count + maxTokens + draftLength < nCtx else { throw MurmureError.llm(tr("texte trop long pour le modèle local.", "text too long for the local model.")) }
        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)
        let nVocab = Int(llama_vocab_n_tokens(vocab))

        var status = tokens.withUnsafeMutableBufferPointer { buf in
            llama_decode(context, llama_batch_get_one(buf.baseAddress, Int32(buf.count)))
        }
        guard status == 0 else { throw MurmureError.llm(tr("échec du décodage (\(status)).", "decoding failed (\(status)).")) }

        func argmax(_ index: Int32) -> llama_token {
            guard let logits = llama_get_logits_ith(context, index) else { return 0 }
            var best = 0
            var bestValue = logits[0]
            for i in 1..<nVocab where logits[i] > bestValue { bestValue = logits[i]; best = i }
            return llama_token(best)
        }

        /// Tokens qui suivent, dans le prompt, la plus longue fin (3, 2 puis 1 token) de la sortie.
        func draft(after generated: [llama_token]) -> [llama_token] {
            for n in stride(from: min(3, generated.count), through: 1, by: -1) {
                let tail = Array(generated.suffix(n))
                var i = tokens.count - n
                while i >= 0 {
                    if Array(tokens[i..<i + n]) == tail {
                        let start = i + n
                        let end = min(tokens.count, start + draftLength)
                        if start < end { return Array(tokens[start..<end]) }
                    }
                    i -= 1
                }
            }
            return []
        }

        var batch = llama_batch_init(Int32(draftLength + 1), 0, 1)
        defer { llama_batch_free(batch) }
        var generated: [llama_token] = []
        var nPast = Int32(tokens.count)
        var next = argmax(-1)
        lastIncomplete = true
        while generated.count < maxTokens {
            if let deadline, Date() > deadline { throw MurmureError.llm(tr("délai dépassé.", "timed out.")) }
            if llama_vocab_is_eog(vocab, next) { lastIncomplete = false; break }
            generated.append(next)
            let proposal = Array(draft(after: generated).prefix(maxTokens - generated.count))
            let input = [next] + proposal
            batch.n_tokens = Int32(input.count)
            for (i, token) in input.enumerated() {
                batch.token[i] = token
                batch.pos[i] = nPast + Int32(i)
                batch.n_seq_id[i] = 1
                batch.seq_id[i]![0] = 0
                batch.logits[i] = 1
            }
            status = llama_decode(context, batch)
            if status != 0 { break }
            var accepted = 0
            var candidate = argmax(0)
            var finished = false
            while accepted < proposal.count, candidate == proposal[accepted] {
                if llama_vocab_is_eog(vocab, candidate) { finished = true; break }
                generated.append(candidate)
                accepted += 1
                candidate = argmax(Int32(accepted))
            }
            nPast += Int32(1 + accepted)
            // Les tokens proposés puis refusés sortent du cache.
            if accepted < proposal.count { _ = llama_memory_seq_rm(memory, 0, nPast, -1) }
            if finished { lastIncomplete = false; break }
            next = candidate
        }
        var output = [UInt8]()
        var piece = [CChar](repeating: 0, count: 256)
        for token in generated {
            let n = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if n > 0 { output += piece[0..<Int(n)].map { UInt8(bitPattern: $0) } }
        }
        return String(decoding: output, as: UTF8.self)
    }

    private func tokenize(vocab: OpaquePointer, text: String) -> [llama_token] {
        let utf8Count = Int32(text.utf8.count)
        let needed = -llama_tokenize(vocab, text, utf8Count, nil, 0, true, true)
        var tokens = [llama_token](repeating: 0, count: Int(max(needed, 1)))
        let n = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), true, true)
        return Array(tokens.prefix(Int(max(n, 0))))
    }

    /// Applique le gabarit de conversation du modèle (ChatML pour Qwen, Gemma, etc.).
    private func formatChat(model: OpaquePointer, messages: [(role: String, content: String)]) -> String {
        let template = llama_model_chat_template(model, nil)
        let roles = messages.map { strdup($0.role) }
        let contents = messages.map { strdup($0.content) }
        defer { (roles + contents).forEach { free($0) } }
        var chat = zip(roles, contents).map { llama_chat_message(role: $0.0, content: $0.1) }
        let total = messages.reduce(0) { $0 + $1.content.utf8.count }
        var buffer = [CChar](repeating: 0, count: total * 2 + 1024)
        var n = llama_chat_apply_template(template, &chat, chat.count, true, &buffer, Int32(buffer.count))
        if n > Int32(buffer.count) {
            buffer = [CChar](repeating: 0, count: Int(n) + 1)
            n = llama_chat_apply_template(template, &chat, chat.count, true, &buffer, Int32(buffer.count))
        }
        guard n > 0 else {
            return messages.map { "<|im_start|>\($0.role)\n\($0.content)<|im_end|>\n" }.joined() + "<|im_start|>assistant\n"
        }
        return String(decoding: buffer[0..<Int(n)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
