// `connectors`: the outside services the user can connect, and a card that connects one, for an
// ordinary conversation (plugins/ios-connectors). On the engine's thread, as the conversation that
// runs it, so the card goes under its `bash` call.
import { runConnectors } from '../plugins/ios-connectors/index.mjs';
import { actionCaller, nativeCommand } from './action-command.mjs';

export const connectorsCommand = (defineCommand) =>
  nativeCommand(defineCommand, 'connectors', async (argv) => runConnectors(argv, actionCaller()));
