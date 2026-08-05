import { streamText } from 'ai';
import { createOpenAICompatible } from '@ai-sdk/openai-compatible';

const openrouter = createOpenAICompatible({
    name: 'openrouter',
    baseURL: 'https://openrouter.ai/api/v1',
    apiKey: process.env.OPENROUTER_API_KEY,
});

const MODEL = 'openrouter/free';

async function main() {
    const prompt = process.argv[2] || 'How does Vogyr keep carpool rides safe for kids?';
    console.log(`\n> ${prompt}\n`);

    const result = streamText({
        model: openrouter.chatModel(MODEL),
        system: 'You are the Vogyr Assistant, a helpful AI helper for Vogyr, a youth-sports carpooling platform in the Seattle Eastside. Be concise and friendly.',
        prompt,
    });

    for await (const textPart of result.textStream) {
        process.stdout.write(textPart);
    }

    console.log();
    console.log('Token usage:', await result.usage);
    console.log('Finish reason:', await result.finishReason);
}

main().catch((error) => {
    console.error('Error:', error.message || error);
    process.exit(1);
});
